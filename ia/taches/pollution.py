"""5.1 — Détection des rejets anormaux et déversements sur les sondes (modèle de comportement normal).

Le réseau apprend ce que chaque sonde DEVRAIT mesurer compte tenu du contexte (point, pluie antécédente,
température, saison, campagne sucrière, fertilisation, chlorophylle) ; une pollution est un écart inexpliqué.
Avantage sur la règle T-SQL (écart à la moyenne des 2 semaines précédentes) : la pluie et la saison sont
expliquées par le modèle, au lieu d'être neutralisées, et l'empreinte transmise au traçage est plus propre.
Apprentissage robuste : on entraîne, on écarte les jours les plus mal expliqués (pollutions probables, aucune
étiquette n'est utilisée), puis on réentraîne."""
from __future__ import annotations

import time

import numpy as np
import pandas as pd

from .. import graphiques as g
from ..config import CODES_GRANDEURS, GRANDEURS_SONDE, HYPERPARAMETRES, POINTS_SONDES
from ..modeles import arret_precoce, fixer_graines, mlp_regression
from . import (Normaliseur, ResultatTache, bornes_temporelles, compte_evenements, dedoublonner, meteo, sauver_modele,
               verdict)

POINTS = [p for p in POINTS_SONDES]
CONTEXTE_METEO = ["api_rapide", "api_lent", "pluie_3j", "temperature_air_c", "temp_air_7j", "ensoleillement_h",
                  "saison_sin", "saison_cos", "campagne_sucriere", "periode_fertilisation"]
LOG = {"turbidite_ntu", "ammonium_mg_l", "conductivite_us"}
# sens de l'écart qui signale une pollution : +1 hausse, -1 baisse, 0 les deux
SENS = {"COND": 1, "NH4": 1, "TURB": 1, "COT": 1, "NO3": 1, "O2": -1, "PH": 0}
PLANCHER = {"COND": 15, "NH4": 0.04, "TURB": 1.0, "COT": 0.3, "NO3": 0.8, "O2": 0.4, "PH": 0.08}   # mêmes planchers que la règle


def preparer(sondes: pd.DataFrame):
    met = meteo(sondes)
    s = sondes[sondes["point"].isin(POINTS)].copy().sort_values(["point", "date_mesure"])
    s = s.drop(columns=[c for c in CONTEXTE_METEO if c in s.columns]).join(met[CONTEXTE_METEO], on="date_mesure")
    s = s.dropna(subset=GRANDEURS_SONDE + ["temperature_c"])
    s["chla_ctx"] = np.log1p(s["chlorophylle_ug_l"].fillna(0))
    s["pluie_3j_brut"] = s["pluie_3j"]
    for c in ("api_rapide", "api_lent", "pluie_3j"):
        s[c] = np.log1p(s[c])
    for k, p in enumerate(POINTS):
        s[f"pt_{k}"] = (s["point"] == p).astype(float)
    entrees = CONTEXTE_METEO + ["temperature_c", "chla_ctx", "pk_km"] + [f"pt_{k}" for k in range(len(POINTS))]
    X = s[entrees].to_numpy(dtype="float64")
    Y = s[GRANDEURS_SONDE].to_numpy(dtype="float64").copy()
    for j, c in enumerate(GRANDEURS_SONDE):
        if c in LOG:
            Y[:, j] = np.log1p(Y[:, j])
    return s.reset_index(drop=True), X, Y


def vers_physique(Y):
    Z = np.array(Y, dtype="float64").copy()
    for j, c in enumerate(GRANDEURS_SONDE):
        if c in LOG:
            Z[:, j] = np.expm1(Z[:, j])
    return Z


def scores_ecarts(ecarts: np.ndarray, echelle: np.ndarray) -> np.ndarray:
    """Écarts réduits orientés (n, 7) -> score = max des écarts dans le sens « pollution »."""
    z = ecarts / echelle
    for j, code in enumerate(CODES_GRANDEURS):
        z[:, j] = z[:, j] * SENS[code] if SENS[code] else np.abs(z[:, j])
    return z


def regle_sql(s: pd.DataFrame) -> pd.DataFrame:
    """Réplique de pilotage.sp_DetecterPollutions (partie RÈGLE) : écart-réduit >= 4 par rapport aux jours J-17..J-3,
    turbidité et COT neutralisés si plus de 10 mm de pluie sur 3 jours."""
    lignes = []
    for p, d in s[s["type_point"].isin(["RIVIERE", "RETENUE", "CAPTAGE"])].groupby("point"):
        d = d.set_index("date_mesure").sort_index()
        d = d[d["suspecte"] == 0]
        d = d.reindex(pd.date_range(d.index.min(), d.index.max(), freq="D"))
        for c, code in zip(GRANDEURS_SONDE, CODES_GRANDEURS):
            ref = d[c].shift(3).rolling(15, min_periods=5)
            moy, ect = ref.mean(), ref.std()
            if code == "TURB":
                ect = np.maximum(ect, 1 + 0.1 * moy)
            else:
                ect = np.maximum(ect, PLANCHER[code])
            ecart = d[c] - moy
            z = ecart / ect
            d[f"z_{code}"] = -z if code == "O2" else (z.abs() if code == "PH" else z)
        humide = d["pluie_3j_brut"] > 10
        d.loc[humide, ["z_TURB", "z_COT"]] = 0
        d["zmax"] = d[[f"z_{c}" for c in CODES_GRANDEURS]].max(axis=1)
        d = d[d["zmax"] >= 4]
        lignes.append(pd.DataFrame({"point": p, "date": d.index, "score": d["zmax"] / 4}))
    return pd.concat(lignes, ignore_index=True) if lignes else pd.DataFrame(columns=["point", "date", "score"])


def filtre_bassin(cand: pd.DataFrame, s: pd.DataFrame, facteur: float) -> pd.DataFrame:
    """Réplique de l'« épisode de bassin » de pilotage.sp_DetecterPollutions : quand le point de référence amont
    (en amont de toutes les sources) est lui-même anormal, l'écart vient de l'amont (crue, ruissellement) ; un point aval
    n'est gardé que si son score dépasse facteur x celui de la référence, et la référence est écartée par temps de pluie."""
    if cand.empty:
        return cand
    pk = s.groupby("point")["pk_km"].first()
    ref = pk.idxmin()
    pluie = s.groupby("date_mesure")["pluie_3j_brut"].first()
    garde = []
    for date, d in cand.groupby("date"):
        r = d[d["point"] == ref]
        if r.empty:
            garde.append(d)
            continue
        aval = d[(d["point"] != ref) & (d["score"] >= facteur * float(r["score"].iloc[0]))]
        garde.append(aval if pluie.get(date, 0) > 10 else pd.concat([r, aval]))
    return pd.concat(garde) if garde else cand.iloc[:0]


def executer(donnees: dict, dossier, contexte: dict) -> ResultatTache:
    hp = HYPERPARAMETRES["NBM_POLLUTION"]
    s, X, Y = preparer(donnees["sondes"])
    debut_val, debut_test = bornes_temporelles(s["date_mesure"])
    app = (s["date_mesure"] < debut_val).to_numpy()
    val = ((s["date_mesure"] >= debut_val) & (s["date_mesure"] < debut_test)).to_numpy()
    tst = (s["date_mesure"] >= debut_test).to_numpy()
    propre = (s["suspecte"] == 0).to_numpy()

    nx, ny = Normaliseur().ajuster(X[app]), Normaliseur().ajuster(Y[app])
    Xn, Yn = nx.transformer(X), ny.transformer(Y)

    t0, epoques, h = time.time(), 0, None
    masque = app & propre
    for passe in range(2):            # passe 2 : sans les jours les plus mal expliqués (pollutions probables)
        fixer_graines()
        modele = mlp_regression(X.shape[1], Y.shape[1], hp["couches"], hp["taux_apprentissage"], nom="comportement_normal")
        h = modele.fit(Xn[masque], Yn[masque], validation_data=(Xn[val & propre], Yn[val & propre]), epochs=hp["epoques_max"],
                       batch_size=hp["lot"], callbacks=arret_precoce(hp["patience"]), verbose=0)
        epoques += len(h.history["loss"])
        if passe == 0:
            err = np.abs(modele.predict(Xn, verbose=0) - Yn).max(axis=1)
            limite = np.percentile(err[masque], 100 - hp["part_ecartee_pct"])
            masque = app & propre & (err <= limite)
    duree = time.time() - t0

    attendu_t = ny.inverser(modele.predict(Xn, verbose=0))
    attendu = vers_physique(attendu_t)
    observe = s[GRANDEURS_SONDE].to_numpy(dtype="float64")
    ecarts = observe - attendu                      # unités physiques : empreinte transmise au traçage
    # le score est calculé dans l'espace du modèle (log pour turbidité, ammonium, conductivité) : le bruit y est
    # homogène, une crue à 100 NTU ne produit pas d'écarts « géants » qui ne sont que du bruit proportionnel
    ecarts_t = Y - attendu_t
    echelle = np.ones_like(ecarts_t)
    for p in POINTS:
        m = (s["point"] == p).to_numpy()
        mad = np.median(np.abs(ecarts_t[m & masque] - np.median(ecarts_t[m & masque], axis=0)), axis=0) * 1.4826
        echelle[m] = np.maximum(mad, 1e-3)
    z = scores_ecarts(ecarts_t, echelle)
    score_brut = z.max(axis=1)
    score_brut[~propre] = 0                      # donnée suspecte : pas de détection
    # seuil : la validation contient elle aussi des pollutions (non étiquetées) ; même hypothèse qu'à l'apprentissage,
    # on écarte les jours les plus extrêmes puis on prend le centile élevé des jours restants (fausse alerte ~1 %)
    v = score_brut[val & propre]
    v = v[v <= np.percentile(v, 100 - hp["part_ecartee_pct"])]
    seuil = float(np.percentile(v, hp["centile_seuil"]))
    s["score"] = score_brut / seuil
    s["anomalie"] = s["score"] >= 1

    # ---- évaluation par épisode sur la période de test (vérité terrain : fenêtres de passage des événements simulés)
    ev = donnees["evenements"]
    fen = ev[(ev["fin_passage"] >= debut_test) & (ev["attenuation"] >= 0.05)].copy()
    fen = fen[fen["point"].isin(POINTS)]
    test = s[tst]
    cand_ia = test.loc[test["anomalie"], ["point", "date_mesure", "score"]].rename(columns={"date_mesure": "date"})
    det_ia = dedoublonner(cand_ia)
    # chaîne de production (mode 2) : candidats IA, filtre « épisode de bassin », puis déduplication
    det_chaine = dedoublonner(filtre_bassin(cand_ia, s, hp["facteur_episode_bassin"]))
    det_regle = regle_sql(s)
    det_regle = dedoublonner(det_regle[det_regle["date"] >= debut_test])
    # système combiné (comme la procédure SQL : candidats IA puis règle sur les autres points)
    comb = pd.concat([det_ia.assign(origine="IA"), det_regle.assign(origine="REGLE")]).drop_duplicates(["point", "date"])
    det_comb = dedoublonner(comb)
    ev_ia, ev_regle, ev_comb, ev_chaine = (compte_evenements(d, fen) for d in (det_ia, det_regle, det_comb, det_chaine))
    f1 = lambda e: 2 * e["rappel"] * e["precision"] / (e["rappel"] + e["precision"]) if e["rappel"] + e["precision"] else 0.0  # noqa: E731

    m = dict(
        metrique_principale="F1 par épisode de pollution (test)",
        valeur_modele=round(f1(ev_ia), 3), reference="Règle T-SQL (écart-réduit >= 4)", valeur_reference=round(f1(ev_regle), 3),
        verdict=verdict(f1(ev_ia), f1(ev_regle), plus_petit_meilleur=False, nom_ref="la règle"),
        ia=ev_ia, regle=ev_regle, ia_plus_regle=ev_comb, f1_ia_plus_regle=round(f1(ev_comb), 3),
        chaine_ia_filtre_bassin=ev_chaine, f1_chaine=round(f1(ev_chaine), 3),
        seuil_score_brut=round(seuil, 3), jours_ecartes_pct=hp["part_ecartee_pct"],
        mae_normalisee_validation=round(float(min(h.history["val_loss"])), 4),
    )
    r = ResultatTache("NBM_POLLUTION", hp, m, duree_s=round(duree, 1), nb_epoques=epoques, nb_app=int(masque.sum()),
                      nb_test=int(tst.sum()), historique=h.history)
    r.fichier_modele = sauver_modele(modele, dossier, "NBM_POLLUTION")

    # ---- scores écrits dans ia.Score_Anomalie (période de test), avec l'empreinte des écarts au comportement normal
    for i in np.where(tst)[0]:
        detail = {c: round(float(ecarts[i, j]), 3) for j, c in enumerate(CODES_GRANDEURS)}
        r.scores.append(dict(type_objet="POINT", objet=s.at[i, "point"], date_score=s.at[i, "date_mesure"].date().isoformat(),
                             score=round(float(score_brut[i]), 4), seuil=round(seuil, 4), est_anomalie=bool(s.at[i, "anomalie"]),
                             detail=detail))

    # ---- graphique : point industriel, score et fenêtres de passage
    for p, nom in (("OER-AVAL-INDUS", "pollution_chronologie_indus.png"), ("OER-AVAL-VILLE", "pollution_chronologie_ville.png")):
        tp = test[test["point"] == p]
        fp = fen[fen["point"] == p]
        r.graphiques.append(g.chronologie_anomalies(tp["date_mesure"], tp["score"], 1.0, list(zip(fp["debut_passage"], fp["fin_passage"])),
                                                    f"Score de pollution au point {p} (test)", dossier, nom, "Passage d'une pollution réelle"))
    r.graphiques.append(g.barres_groupees(["Rappel (épisodes)", "Précision (alertes)"],
                                          {"Règle T-SQL": [ev_regle["rappel"], ev_regle["precision"]],
                                           "IA (comportement normal)": [ev_ia["rappel"], ev_ia["precision"]],
                                           "IA + règle": [ev_comb["rappel"], ev_comb["precision"]],
                                           "IA + filtre de bassin (production)": [ev_chaine["rappel"], ev_chaine["precision"]]},
                                          "Détection des pollutions sur la période de test", "taux", dossier, "pollution_comparaison.png"))

    # anomalies transmises au traçage : (point, date, écarts)
    contexte["anomalies_pollution"] = pd.DataFrame(
        [dict(point=s.at[i, "point"], date=s.at[i, "date_mesure"], pk=s.at[i, "pk_km"],
              humide=bool(s.at[i, "pluie_3j_brut"] > 10), **{c: ecarts[i, j] for j, c in enumerate(CODES_GRANDEURS)})
         for i in np.where(s["anomalie"].to_numpy())[0]])
    contexte["ecarts_tous"] = pd.DataFrame({"point": s["point"], "date": s["date_mesure"], "pk": s["pk_km"],
                                            **{c: ecarts[:, j] for j, c in enumerate(CODES_GRANDEURS)}})
    contexte["residus_normaux"] = ecarts[masque & ~s["anomalie"].to_numpy()]
    contexte["fenetres_pollution"] = ev
    contexte["debut_test"] = debut_test
    return r

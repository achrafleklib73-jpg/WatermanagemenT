"""5.2 — Maintenance prédictive des pompes (exhaure, refoulement, forages, pompes doseuses).

Un autoencodeur apprend la « signature » normale de 7 jours de fonctionnement (vibration, température du palier,
courant, débit), normalisée équipement par équipement. Une pompe qui se dégrade (roulement, cavitation, usure)
produit des fenêtres qu'il reconstruit mal : l'erreur de reconstruction devient une alerte AVANT la panne.
Référence : la règle d'alarme vibratoire ISO 10816 (vibration > seuil de l'équipement), qui ne voit rien sur les
pompes doseuses (pas de capteur de vibration) et réagit tard sur les autres."""
from __future__ import annotations

import time

import numpy as np
import pandas as pd

from .. import graphiques as g
from ..config import HYPERPARAMETRES
from ..modeles import arret_precoce, autoencodeur, fixer_graines
from . import ResultatTache, bornes_temporelles, sauver_modele, verdict

CAPTEURS = ["vibration_mm_s", "temperature_palier_c", "courant_a", "debit_m3h"]


def fenetres_equipement(d: pd.DataFrame, L: int, ref: pd.Series):
    """Fenêtres glissantes de L jours, chaque capteur réduit par les statistiques saines de l'équipement."""
    d = d.set_index("date_mesure").sort_index()
    d = d.reindex(pd.date_range(d.index.min(), d.index.max(), freq="D"))
    Z = pd.DataFrame(index=d.index)
    for c in CAPTEURS:
        m, s = ref[f"{c}_m"], ref[f"{c}_s"]
        Z[c] = ((d[c] - m) / s) if np.isfinite(m) and s > 0 else 0.0
    Z = Z.ffill().fillna(0).clip(-8, 8)
    V = Z.to_numpy(dtype="float32")
    X = np.stack([V[t - L + 1:t + 1].ravel() for t in range(L - 1, len(V))]) if len(V) >= L else np.empty((0, L * len(CAPTEURS)))
    return d.index[L - 1:], X, d.iloc[L - 1:]


def executer(donnees: dict, dossier, contexte: dict) -> ResultatTache:
    hp = HYPERPARAMETRES["AE_MAINTENANCE"]
    L, horizon = hp["fenetre_jours"], hp["jours_alerte_max"]
    eq = donnees["equipements"].copy()
    debut_val, debut_test = bornes_temporelles(eq["date_mesure"])
    # état sain attesté par le carnet de maintenance : loin de la panne suivante, et après la remise en service
    sain = (eq["jours_avant_panne"].isna() | (eq["jours_avant_panne"] > 40)) & (eq["jours_depuis_panne"].isna() | (eq["jours_depuis_panne"] > 3))
    stats = {}
    for code, d in eq[sain & (eq["date_mesure"] < debut_val)].groupby("equipement"):
        stats[code] = pd.Series({**{f"{c}_m": d[c].median() for c in CAPTEURS},
                                 **{f"{c}_s": max(d[c].std(), 1e-3) if d[c].notna().any() else np.nan for c in CAPTEURS}})

    lignes, blocs = [], []
    for code, d in eq.groupby("equipement"):
        if code not in stats:
            continue
        dates, X, brut = fenetres_equipement(d, L, stats[code])
        info = brut[["jours_avant_panne", "jours_depuis_panne", "vibration_mm_s", "seuil_vibration"]].reset_index(drop=True)
        info["equipement"], info["date"], info["type_equipement"] = code, dates, d["type_equipement"].iloc[0]
        lignes.append(info)
        blocs.append(X)
    info = pd.concat(lignes, ignore_index=True)
    X = np.vstack(blocs).astype("float32")
    sain_w = ((info["jours_avant_panne"].isna() | (info["jours_avant_panne"] > 40)) &
              (info["jours_depuis_panne"].isna() | (info["jours_depuis_panne"] > L + 3))).to_numpy()
    app = (info["date"] < debut_val).to_numpy()
    calib = ((info["date"] >= debut_val) & (info["date"] < debut_test)).to_numpy()

    fixer_graines()
    t0 = time.time()
    modele = autoencodeur(X.shape[1], hp["couches"], hp["taux_apprentissage"], nom="autoencodeur_maintenance")
    h = modele.fit(X[app & sain_w], X[app & sain_w], validation_data=(X[calib & sain_w], X[calib & sain_w]), epochs=hp["epoques_max"],
                   batch_size=hp["lot"], callbacks=arret_precoce(hp["patience"]), verbose=0)
    duree = time.time() - t0
    rec = modele.predict(X, verbose=0, batch_size=4096)
    err_capteur = ((X - rec) ** 2).reshape(len(X), L, len(CAPTEURS)).mean(axis=1)
    info["score_brut"] = err_capteur.mean(axis=1)
    info["score_brut"] = info.groupby("equipement")["score_brut"].transform(lambda v: v.rolling(3, min_periods=1).mean())
    seuil = float(np.percentile(info.loc[calib & sain_w, "score_brut"], hp["centile_seuil"]))
    info["score"] = info["score_brut"] / seuil
    info["alerte_ia"] = info["score"] >= 1
    info["alerte_regle"] = info["vibration_mm_s"] > info["seuil_vibration"]

    # ---- évaluation hors apprentissage (validation + test) : pannes anticipées, délai, fausses alertes
    hors = info[~app].copy()
    pannes = eq[eq["jours_avant_panne"] == 0][["equipement", "date_mesure"]].drop_duplicates()
    pannes = pannes[pannes["date_mesure"] >= debut_val + pd.Timedelta(days=horizon)]

    def evaluer(col):
        detectees, delais = 0, []
        for _, p in pannes.iterrows():
            f = hors[(hors["equipement"] == p["equipement"]) & (hors["date"] < p["date_mesure"]) &
                     (hors["date"] >= p["date_mesure"] - pd.Timedelta(days=horizon)) & hors[col]]
            if len(f):
                detectees += 1
                delais.append((p["date_mesure"] - f["date"].min()).days)
        # fausse alerte : épisode d'alerte (jours consécutifs) qui ne précède aucune panne dans les 25 jours
        fausses = 0
        for code, d in hors[hors[col]].groupby("equipement"):
            episodes = (d["date"].diff().dt.days.fillna(99) > 2).cumsum()
            for _, ep in d.groupby(episodes):
                debut = ep["date"].min()
                ok = pannes[(pannes["equipement"] == code) & (pannes["date_mesure"] > debut) &
                            (pannes["date_mesure"] <= debut + pd.Timedelta(days=horizon))]
                recent = eq[(eq["equipement"] == code) & (eq["jours_avant_panne"] == 0) &
                            (eq["date_mesure"] <= debut) & (eq["date_mesure"] >= debut - pd.Timedelta(days=L + 3))]
                fausses += int(ok.empty and recent.empty)
        return dict(pannes=int(len(pannes)), anticipees=detectees, rappel=round(detectees / max(len(pannes), 1), 3),
                    delai_moyen_j=round(float(np.mean(delais)), 1) if delais else None, fausses_alertes=fausses)

    e_ia, e_regle = evaluer("alerte_ia"), evaluer("alerte_regle")
    m = dict(
        metrique_principale="Pannes anticipées (hors apprentissage)",
        valeur_modele=e_ia["rappel"], reference="Alarme vibratoire ISO 10816", valeur_reference=e_regle["rappel"],
        verdict=verdict(e_ia["rappel"], e_regle["rappel"], plus_petit_meilleur=False, nom_ref="l'alarme vibratoire")
                + f" ; délai moyen {e_ia['delai_moyen_j']} j contre {e_regle['delai_moyen_j']} j",
        ia=e_ia, regle=e_regle, seuil_score=round(seuil, 5), equipements=int(info["equipement"].nunique()),
        periode_evaluee=f"{debut_val.date()} -> fin (validation + test, jamais vue à l'apprentissage)",
    )
    r = ResultatTache("AE_MAINTENANCE", hp, m, duree_s=round(duree, 1), nb_epoques=len(h.history["loss"]),
                      nb_app=int((app & sain_w).sum()), nb_test=int((~app).sum()), historique=h.history)
    r.fichier_modele = sauver_modele(modele, dossier, "AE_MAINTENANCE")
    for i in np.where((info["date"] >= debut_test).to_numpy())[0]:
        row = info.iloc[i]
        r.scores.append(dict(type_objet="EQUIPEMENT", objet=row["equipement"], date_score=row["date"].date().isoformat(),
                             score=round(float(row["score_brut"]), 5), seuil=round(seuil, 5), est_anomalie=bool(row["alerte_ia"]),
                             detail={c: round(float(err_capteur[i, k]), 4) for k, c in enumerate(CAPTEURS)}))

    # graphique : l'équipement dont une panne tombe hors apprentissage
    if len(pannes):
        p = pannes.iloc[0]
        d = hors[hors["equipement"] == p["equipement"]]
        r.graphiques.append(g.chronologie_anomalies(d["date"], d["score"], 1.0,
                                                    [(p["date_mesure"] - pd.Timedelta(days=horizon), p["date_mesure"])],
                                                    f"Score de dégradation de {p['equipement']} avant sa panne", dossier,
                                                    "maintenance_chronologie.png", "Fenêtre d'anticipation (25 j)",
                                                    pannes=list(pannes[pannes["equipement"] == p["equipement"]]["date_mesure"])))
    r.graphiques.append(g.barres_groupees(["Pannes anticipées", "Fausses alertes"],
                                          {"Alarme vibratoire": [e_regle["anticipees"], e_regle["fausses_alertes"]],
                                           "Autoencodeur": [e_ia["anticipees"], e_ia["fausses_alertes"]]},
                                          f"Maintenance prédictive ({e_ia['pannes']} pannes hors apprentissage)", "nombre",
                                          dossier, "maintenance_comparaison.png"))
    return r

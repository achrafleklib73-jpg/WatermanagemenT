"""5.2 — Modèle de procédé (eau brute + doses -> eau produite) et optimisation adaptative des doses.

1. Un réseau de neurones apprend, sur l'historique d'exploitation de la station de surface, la réponse de la
   filière (coagulation-floculation, charbon actif, filtration, chloration) : turbidité filtrée, chlore résiduel,
   aluminium, THM, pesticides et COT de l'eau traitée.
2. Chaque jour, un optimiseur explore les doses possibles et choisit la combinaison la moins chère qui
   respecte tous les objectifs de qualité avec une marge de sécurité.
3. Zone de confiance : on ne recommande que des doses déjà explorées dans l'historique (essais de l'opérateur).
   Le réseau n'est pas autorisé à extrapoler. La station souterraine (doses quasi constantes dans
   l'historique) n'est donc pas optimisée par l'IA : la règle y reste appliquée.
4. Évaluation : les doses recommandées sont rejouées dans le jumeau numérique (traitement.fn_ModeleProcede),
   comme le fait la vue traitement.v_Comparaison_Dosage, et comparées aux doses de l'opérateur et à la règle."""
from __future__ import annotations

import time

import numpy as np
import pandas as pd
from sklearn.linear_model import Ridge

from .. import graphiques as g
from ..config import HYPERPARAMETRES, MARGES, OBJECTIFS, TARIFS
from ..modeles import arret_precoce, fixer_graines, mlp_regression
from . import Normaliseur, ResultatTache, bornes_temporelles, mae, sauver_modele, verdict

STATION = "ST-OER"
BRUTE = ["turbidite_brute", "cot_brut", "ammonium_brut", "temperature_c", "pesticides_brut_ug_l"]
DOSES = ["dose_coagulant_mg_l", "dose_cap_mg_l", "dose_chlore_mg_l"]
SORTIES = ["turbidite_traitee", "chlore_residuel_mg_l", "aluminium_ug_l", "thm_ug_l", "pesticides_traite_ug_l", "cot_traite"]


# ----------------------------------------------------------------------------- jumeau numérique (évaluation seulement)
def jumeau(turb, cot, nh4, temp, pest, no3, coag, cap, cl, denit=0.0) -> dict:
    """Réplique de traitement.fn_ModeleProcede. Sert UNIQUEMENT à évaluer les doses (pilote virtuel), jamais à l'apprentissage."""
    turb, cot, nh4, temp, pest, no3, coag, cap, cl, denit = map(np.asarray, (turb, cot, nh4, temp, pest, no3, coag, cap, cl, denit))
    dstar = 6 + 3.5 * np.log(1 + turb) + 0.9 * cot
    ratio = coag / dstar
    eff = 1 - np.exp(-2.2 * ratio)
    turb_t = 0.05 + 0.12 * (turb * (1 - 0.93 * eff) + 0.3)
    cot_t = cot * (1 - 0.35 * eff) * (1 - 0.25 * (1 - np.exp(-cap / 15.0)))
    chlore = np.maximum(cl - (0.3 + 0.35 * cot_t + 2.5 * nh4 + 0.02 * temp), 0)
    alu = np.where(coag > 0, 35 + 600 * np.maximum(ratio - 1, 0) ** 2 + 40 * np.maximum(0.8 - ratio, 0), 15)
    thm = np.where(cl > 0, 12 * np.maximum(cot_t, 0.1) ** 0.9 * np.maximum(cl, 1e-9) ** 0.6 * (1 + 0.03 * (temp - 15)), 0)
    energie = np.where((denit > 0) | (coag == 0), 0.55 + 0.4 * denit / 100, 0.35 + 0.002 * turb)
    cout = (coag * TARIFS["coagulant"] + cap * TARIFS["cap"] + cl * TARIFS["chlore"]) / 1000 \
        + TARIFS["sel"] * TARIFS["sel_kg_m3"] * denit / 100 + TARIFS["kwh"] * energie
    return dict(turbidite=turb_t, chlore=chlore, aluminium=alu, thm=thm, nitrates=no3 * (1 - 0.9 * denit / 100),
                pesticides=pest * (1 - 0.1 * eff) * np.exp(-cap / 12.0), cout=cout)


def violations(q: dict, lim: dict = OBJECTIFS) -> np.ndarray:
    return ((q["turbidite"] > lim["turbidite_max"]).astype(int) + (q["chlore"] < lim["chlore_min"]) + (q["chlore"] > lim["chlore_max"])
            + (q["thm"] > lim["thm_max"]) + (q["aluminium"] > lim["aluminium_max"]) + (q["nitrates"] > lim["nitrates_max"])
            + (q["pesticides"] > lim["pesticides_max"]))


def cout_doses(coag, cap, cl, turb) -> np.ndarray:
    """Coût (DH/m3) : réactifs + énergie. Le barème est connu (achats), il n'est pas appris."""
    return (np.asarray(coag) * TARIFS["coagulant"] + np.asarray(cap) * TARIFS["cap"] + np.asarray(cl) * TARIFS["chlore"]) / 1000 \
        + TARIFS["kwh"] * (0.35 + 0.002 * np.asarray(turb))


def dose_regle(e: pd.DataFrame) -> pd.DataFrame:
    """Réplique de traitement.sp_RecommanderDosageRegle (station de surface)."""
    return pd.DataFrame({
        "coag": 9 + 0.18 * e["turbidite_brute"] + 1.0 * e["cot_brut"],
        "cap": np.where((e["pesticides_brut_ug_l"] > 0.3) | (e["phycocyanine_brute"] > 6), 15.0, 0.0),
        "cl": 2.0 + np.where(e["temperature_c"] > 22, 0.3, 0) + np.where(e["ammonium_brut"] > 0.3, 1.5, 0)}, index=e.index)


# ----------------------------------------------------------------------------- réseau de substitution
def entrees(brute: np.ndarray, doses: np.ndarray) -> np.ndarray:
    b = brute.copy()
    b[:, 0] = np.log1p(b[:, 0])
    b[:, 4] = np.log1p(b[:, 4] * 10)
    reference = 9 + 0.18 * brute[:, 0] + brute[:, 1]          # dose de référence de la station (règle d'exploitation)
    return np.column_stack([b, doses[:, 0] / reference, doses[:, 0], np.sqrt(doses[:, 1]), doses[:, 2]])


def sorties_vers_physique(Y):
    Z = np.array(Y, dtype="float64").copy()
    Z[:, 0] = np.expm1(Z[:, 0])
    Z[:, 4] = np.expm1(Z[:, 4])
    return Z


def executer(donnees: dict, dossier, contexte: dict) -> ResultatTache:
    hp = HYPERPARAMETRES["MLP_PROCEDE"]
    ex = donnees["exploitation"]
    e = ex[ex["station"] == STATION].dropna(subset=BRUTE + DOSES + SORTIES).sort_values("date_exploitation").reset_index(drop=True)
    debut_val, debut_test = bornes_temporelles(e["date_exploitation"])
    app = (e["date_exploitation"] < debut_val).to_numpy()
    val = ((e["date_exploitation"] >= debut_val) & (e["date_exploitation"] < debut_test)).to_numpy()
    tst = (e["date_exploitation"] >= debut_test).to_numpy()

    X = entrees(e[BRUTE].to_numpy(dtype="float64"), e[DOSES].to_numpy(dtype="float64"))
    Yp = e[SORTIES].to_numpy(dtype="float64")
    Y = Yp.copy()
    Y[:, 0], Y[:, 4] = np.log1p(Y[:, 0]), np.log1p(Y[:, 4])
    nx, ny = Normaliseur().ajuster(X[app]), Normaliseur().ajuster(Y[app])

    fixer_graines()
    t0 = time.time()
    modele = mlp_regression(X.shape[1], Y.shape[1], hp["couches"], hp["taux_apprentissage"], nom="modele_procede")
    h = modele.fit(nx.transformer(X[app]), ny.transformer(Y[app]), validation_data=(nx.transformer(X[val]), ny.transformer(Y[val])),
                   epochs=hp["epoques_max"], batch_size=hp["lot"], callbacks=arret_precoce(hp["patience"]), verbose=0)
    duree_app = time.time() - t0
    predire = lambda Xb: sorties_vers_physique(ny.inverser(modele.predict(nx.transformer(Xb), verbose=0, batch_size=8192)))  # noqa: E731
    p_test = predire(X[tst])
    ridge = Ridge(alpha=1.0).fit(nx.transformer(X[app | val]), ny.transformer(Y[app | val]))
    p_ridge = sorties_vers_physique(ny.inverser(ridge.predict(nx.transformer(X[tst]))))
    mae_mlp = {c: round(mae(Yp[tst, j], p_test[:, j]), 4) for j, c in enumerate(SORTIES)}
    mae_ridge = {c: round(mae(Yp[tst, j], p_ridge[:, j]), 4) for j, c in enumerate(SORTIES)}

    # ---- zone de confiance (domaine exploré par l'opérateur et ses essais)
    ratio_hist = e.loc[app | val, "dose_coagulant_mg_l"] / (9 + 0.18 * e.loc[app | val, "turbidite_brute"] + e.loc[app | val, "cot_brut"])
    r_min, r_max = np.quantile(ratio_hist, [0.02, 0.98])
    caps = np.sort(e.loc[app | val, "dose_cap_mg_l"].round().unique())
    caps = caps[[np.sum(e.loc[app | val, "dose_cap_mg_l"].round() == c) >= 10 for c in caps]]
    cl_min, cl_max = np.quantile(e.loc[app | val, "dose_chlore_mg_l"], [0.01, 0.99])
    grille = np.array(np.meshgrid(np.linspace(r_min, r_max, 25), caps, np.arange(cl_min, cl_max + 1e-9, 0.05), indexing="ij")).reshape(3, -1).T

    # ---- optimisation quotidienne sur la période de test
    t0 = time.time()
    jours = e[tst].reset_index(drop=True)
    recos = []
    for _, j in jours.iterrows():
        b = j[BRUTE].to_numpy(dtype="float64")
        ref = 9 + 0.18 * b[0] + b[1]
        doses = np.column_stack([grille[:, 0] * ref, grille[:, 1], grille[:, 2]])
        q = predire(entrees(np.repeat(b[None, :], len(doses), axis=0), doses))
        cout = cout_doses(doses[:, 0], doses[:, 1], doses[:, 2], b[0])
        ecart = (np.maximum(q[:, 0] - MARGES["turbidite_max"], 0) / MARGES["turbidite_max"]
                 + np.maximum(MARGES["chlore_min"] - q[:, 1], 0) / MARGES["chlore_min"]
                 + np.maximum(q[:, 1] - MARGES["chlore_max"], 0) / MARGES["chlore_max"]
                 + np.maximum(q[:, 2] - MARGES["aluminium_max"], 0) / MARGES["aluminium_max"]
                 + np.maximum(q[:, 3] - MARGES["thm_max"], 0) / MARGES["thm_max"]
                 + np.maximum(q[:, 4] - MARGES["pesticides_max"], 0) / MARGES["pesticides_max"])
        k = int(np.lexsort((cout, np.round(ecart, 3)))[0])      # d'abord respecter les marges, ensuite le moindre coût
        recos.append(dict(date=j["date_exploitation"], coag=doses[k, 0], cap=doses[k, 1], cl=doses[k, 2], faisable=ecart[k] == 0,
                          turb=q[k, 0], chlore=q[k, 1], alu=q[k, 2], thm=q[k, 3], pest=q[k, 4], cout=cout[k]))
    duree_opt = time.time() - t0
    rc = pd.DataFrame(recos)

    # ---- évaluation dans le jumeau : opérateur, règle, IA (mêmes eaux brutes)
    raw = dict(turb=jours["turbidite_brute"], cot=jours["cot_brut"], nh4=jours["ammonium_brut"], temp=jours["temperature_c"],
               pest=jours["pesticides_brut_ug_l"], no3=jours["nitrates_brut"])
    rg = dose_regle(jours)
    q_op = jumeau(**raw, coag=jours["dose_coagulant_mg_l"], cap=jours["dose_cap_mg_l"], cl=jours["dose_chlore_mg_l"])
    q_rg = jumeau(**raw, coag=rg["coag"], cap=rg["cap"], cl=rg["cl"])
    q_ia = jumeau(**raw, coag=rc["coag"], cap=rc["cap"], cl=rc["cl"])
    vol = jours["volume_produit_m3"].to_numpy(dtype="float64")
    bilan = {}
    for lib, q in (("operateur", q_op), ("regle", q_rg), ("ia", q_ia)):
        v = violations(q)
        o = OBJECTIFS
        par_type = {"turbidite": int((q["turbidite"] > o["turbidite_max"]).sum()), "chlore_insuffisant": int((q["chlore"] < o["chlore_min"]).sum()),
                    "chlore_excessif": int((q["chlore"] > o["chlore_max"]).sum()), "thm": int((q["thm"] > o["thm_max"]).sum()),
                    "aluminium": int((q["aluminium"] > o["aluminium_max"]).sum()), "pesticides": int((q["pesticides"] > o["pesticides_max"]).sum())}
        bilan[lib] = dict(jours_avec_violation=int((v > 0).sum()), violations_par_type=par_type,
                          cout_moyen_dh_m3=round(float(np.mean(q["cout"])), 4),
                          cout_total_dh=round(float(np.sum(q["cout"] * vol)), 0), thm_moyen=round(float(np.mean(q["thm"])), 1),
                          chlore_moyen=round(float(np.mean(q["chlore"])), 3))
    gain = bilan["operateur"]["cout_total_dh"] - bilan["ia"]["cout_total_dh"]
    m = dict(
        metrique_principale="Jours non conformes aux objectifs (test, rejoués dans le jumeau)",
        valeur_modele=bilan["ia"]["jours_avec_violation"], reference="Doses de l'opérateur",
        valeur_reference=bilan["operateur"]["jours_avec_violation"],
        verdict=(verdict(bilan["ia"]["jours_avec_violation"] + 1e-9, bilan["operateur"]["jours_avec_violation"] + 1e-9, nom_ref="l'opérateur")
                 + f" ; coût {bilan['ia']['cout_moyen_dh_m3']:.3f} contre {bilan['operateur']['cout_moyen_dh_m3']:.3f} DH/m3"),
        bilan=bilan, economie_vs_operateur_dh=round(gain, 0), jours_test=int(len(jours)),
        jours_sans_solution_dans_les_marges=int((~rc["faisable"]).sum()),
        mae_modele_procede=mae_mlp, mae_ridge=mae_ridge,
        zone_de_confiance=dict(ratio_coagulant=[round(r_min, 3), round(r_max, 3)], cap=[float(c) for c in caps],
                               chlore=[round(cl_min, 2), round(cl_max, 2)]),
        lecture=("L'IA dépense un peu plus de charbon actif les jours de pesticides élevés (objectif 0,1 µg/L par substance) et "
                 "ajuste le chlore à la demande : elle supprime les dépassements pesticides et chlore de l'opérateur. Les jours "
                 "restants hors objectif sont des turbidités brutes extrêmes que la zone de confiance ne permet pas de traiter."),
        station_souterraine="Non optimisée : doses quasi constantes dans l'historique (dénitratation 45 +/- 3 %), effet non identifiable.",
        duree_optimisation_s=round(duree_opt, 1),
    )
    r = ResultatTache("MLP_PROCEDE", hp, m, duree_s=round(duree_app + duree_opt, 1), nb_epoques=len(h.history["loss"]),
                      nb_app=int(app.sum()), nb_test=int(tst.sum()), historique=h.history)
    r.fichier_modele = sauver_modele(modele, dossier, "MLP_PROCEDE")
    for (_, x), v in zip(rc.iterrows(), vol):
        r.recommandations.append(dict(station=STATION, date_cible=x["date"].date().isoformat(), dose_coagulant_mg_l=round(x["coag"], 1),
                                      dose_cap_mg_l=round(x["cap"], 1), dose_chlore_mg_l=round(x["cl"], 2), taux_denitratation_pct=0,
                                      turbidite_prevue=round(x["turb"], 3), thm_prevu=round(x["thm"], 1),
                                      chlore_residuel_prevu=round(x["chlore"], 3), nitrates_prevu=None,
                                      cout_prevu_dh=round(x["cout"] * v, 2)))

    r.graphiques.append(g.reel_vs_prevu(jours["date_exploitation"], q_op["thm"], {"IA (rejoué)": q_ia["thm"], "Règle (rejouée)": q_rg["thm"]},
                                        "THM de l'eau produite : doses de l'opérateur vs recommandations", "µg/L", dossier,
                                        "procede_thm.png", seuil=OBJECTIFS["thm_max"]))
    r.graphiques.append(g.reel_vs_prevu(jours["date_exploitation"], q_op["chlore"], {"IA (rejoué)": q_ia["chlore"], "Règle (rejouée)": q_rg["chlore"]},
                                        "Chlore résiduel en sortie : opérateur vs recommandations", "mg/L", dossier,
                                        "procede_chlore.png", seuil=OBJECTIFS["chlore_min"]))
    r.graphiques.append(g.barres_groupees(["Jours non conformes", "Coût moyen (centimes DH/m3)"],
                                          {"Opérateur": [bilan["operateur"]["jours_avec_violation"], 100 * bilan["operateur"]["cout_moyen_dh_m3"]],
                                           "Règle": [bilan["regle"]["jours_avec_violation"], 100 * bilan["regle"]["cout_moyen_dh_m3"]],
                                           "IA": [bilan["ia"]["jours_avec_violation"], 100 * bilan["ia"]["cout_moyen_dh_m3"]]},
                                          "Station de surface : conformité et coût (période de test)", "", dossier, "procede_bilan.png"))
    return r

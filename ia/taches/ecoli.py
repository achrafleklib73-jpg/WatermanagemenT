"""5.1 — Risque de contamination fécale (E. coli > 2000 UFC/100 mL) estimé chaque jour à partir des sondes.

Le résultat microbiologique du laboratoire arrive 24 à 48 h après le prélèvement et n'est disponible qu'une
fois par semaine. Les sondes (turbidité, ammonium, conductivité, oxygène) et la pluie sont des indicateurs
indirects disponibles en continu : le modèle donne chaque jour une probabilité de contamination, qui
déclenche un prélèvement renforcé (pilotage.sp_AlerterRisqueMicrobio). Le seuil privilégie le rappel (F2) :
manquer une contamination coûte plus cher qu'un prélèvement de trop."""
from __future__ import annotations

import time

import numpy as np
import pandas as pd
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import fbeta_score, precision_score, recall_score, roc_auc_score, roc_curve

from .. import graphiques as g
from ..config import HYPERPARAMETRES, POINTS_SONDES
from ..explicabilite import groupes_par_prefixe, importance_permutation
from ..modeles import arret_precoce, fixer_graines, mlp_classification
from . import Normaliseur, ResultatTache, bornes_temporelles, meteo, sauver_modele, verdict

GRANDEURS = ["turbidite_ntu", "ammonium_mg_l", "conductivite_us", "cot_mg_l", "oxygene_mg_l", "temperature_c", "nitrates_mg_l"]


def caracteristiques(sondes: pd.DataFrame) -> pd.DataFrame:
    met = meteo(sondes)
    s = sondes[sondes["point"].isin(POINTS_SONDES)][["date_mesure", "point", "type_point", "pk_km"] + GRANDEURS].copy()
    s = s.join(met[["pluie_mm", "pluie_3j", "api_rapide", "saison_sin", "saison_cos"]], on="date_mesure")
    s = s.sort_values(["point", "date_mesure"])
    s["turb_var"] = s.groupby("point")["turbidite_ntu"].transform(lambda v: np.log1p(v) - np.log1p(v).shift(1).rolling(7, min_periods=1).median())
    for c in ("turbidite_ntu", "ammonium_mg_l", "pluie_mm", "pluie_3j", "api_rapide"):
        s[c] = np.log1p(s[c])
    s["retenue"] = s["type_point"].isin(["RETENUE", "CAPTAGE"]).astype(float)
    return s.dropna().reset_index(drop=True)


ENTREES = GRANDEURS + ["pluie_mm", "pluie_3j", "api_rapide", "saison_sin", "saison_cos", "turb_var", "retenue", "pk_km"]


def seuil_f2(y, p, beta=2):
    grille = np.linspace(0.05, 0.9, 86)
    scores = [fbeta_score(y, p >= t, beta=beta, zero_division=0) for t in grille]
    return float(grille[int(np.argmax(scores))])


def executer(donnees: dict, dossier, contexte: dict) -> ResultatTache:
    hp = HYPERPARAMETRES["MLP_ECOLI"]
    s = caracteristiques(donnees["sondes"])
    labo = donnees["labo"]
    ec = labo[labo["parametre"] == "ECOLI"][["date_prelevement", "point", "valeur"]]
    d = ec.merge(s, left_on=["date_prelevement", "point"], right_on=["date_mesure", "point"])
    d = d.sort_values("date_prelevement").reset_index(drop=True)
    y = (d["valeur"] > hp["seuil_ecoli"]).astype(int).to_numpy()
    X = d[ENTREES].to_numpy(dtype="float64")

    debut_val, debut_test = bornes_temporelles(d["date_prelevement"], part_test=hp["part_test"])
    app = (d["date_prelevement"] < debut_val).to_numpy()
    val = ((d["date_prelevement"] >= debut_val) & (d["date_prelevement"] < debut_test)).to_numpy()
    tst = (d["date_prelevement"] >= debut_test).to_numpy()
    nx = Normaliseur().ajuster(X[app])
    Xn = nx.transformer(X)

    fixer_graines()
    t0 = time.time()
    poids = {0: 1.0, 1: float((y[app] == 0).sum() / max((y[app] == 1).sum(), 1))}
    modele = mlp_classification(X.shape[1], 1, hp["couches"], hp["taux_apprentissage"], hp["dropout"], nom="risque_ecoli")
    h = modele.fit(Xn[app], y[app], validation_data=(Xn[val], y[val]), epochs=hp["epoques_max"], batch_size=hp["lot"],
                   class_weight=poids, callbacks=arret_precoce(hp["patience"]), verbose=0)
    duree = time.time() - t0
    p_mlp = modele.predict(Xn, verbose=0)[:, 0]
    logit = LogisticRegression(max_iter=2000, class_weight="balanced").fit(Xn[app], y[app])
    p_log = logit.predict_proba(Xn)[:, 1]

    def evaluer(p):
        t = seuil_f2(y[val], p[val], hp["beta"])
        pred = p[tst] >= t
        return dict(seuil=round(t, 3), auc=round(roc_auc_score(y[tst], p[tst]), 3) if len(set(y[tst])) > 1 else None,
                    f2=round(fbeta_score(y[tst], pred, beta=hp["beta"], zero_division=0), 3),
                    rappel=round(recall_score(y[tst], pred, zero_division=0), 3),
                    precision=round(precision_score(y[tst], pred, zero_division=0), 3),
                    prelevements_declenches=int(pred.sum()))

    e_mlp, e_log = evaluer(p_mlp), evaluer(p_log)
    m = dict(
        metrique_principale="F2 contamination fécale (test)",
        valeur_modele=e_mlp["f2"], reference="Régression logistique", valeur_reference=e_log["f2"],
        verdict=verdict(e_mlp["f2"], e_log["f2"], plus_petit_meilleur=False, nom_ref="la régression logistique"),
        mlp=e_mlp, logistique=e_log, positifs_test=int(y[tst].sum()), echantillons_test=int(tst.sum()),
        taux_positifs_apprentissage=round(float(y[app].mean()), 3),
        note="Le seuil de décision est choisi sur la validation puis figé ; SEUIL_RISQUE_ECOLI (ref.Parametre) l'applique en production.",
    )
    r = ResultatTache("MLP_ECOLI", hp, m, duree_s=round(duree, 1), nb_epoques=len(h.history["loss"]), nb_app=int(app.sum()),
                      nb_test=int(tst.sum()), historique=h.history)
    r.fichier_modele = sauver_modele(modele, dossier, "MLP_ECOLI")

    # prévisions quotidiennes du risque pour tous les points équipés de sonde, période de test
    debut_test_global = contexte.get("debut_test", debut_test)
    jours = s[s["date_mesure"] >= debut_test_global]
    # la probabilité est recalibrée pour que le seuil F2 corresponde à SEUIL_RISQUE_ECOLI (0,5)
    t = e_mlp["seuil"]
    p_j = modele.predict(nx.transformer(jours[ENTREES].to_numpy(dtype="float64")), verbose=0)[:, 0]
    p_cal = np.where(p_j < t, 0.5 * p_j / t, 0.5 + 0.5 * (p_j - t) / (1 - t))
    for (_, row), v in zip(jours.iterrows(), p_cal):
        r.previsions.append(dict(type_prevision="RISQUE_ECOLI", point=row["point"], date_generation=row["date_mesure"].date().isoformat(),
                                 date_cible=row["date_mesure"].date().isoformat(), horizon_j=0, valeur=round(float(v), 4)))

    # explicabilité : quels indicateurs signalent une contamination fécale ? (perte d'AUC quand on les mélange)
    groupes = groupes_par_prefixe(ENTREES, {"pluie": ("pluie", "api_"), "saison": ("saison",), "position": ("pk_km", "retenue")})
    imp = importance_permutation(lambda Z: modele.predict(Z, verbose=0)[:, 0], Xn[app | val], y[app | val],
                                 lambda a, b: -roc_auc_score(a, b), groupes)
    m["importance_variables"] = imp
    r.graphiques.append(g.importance(imp, "Indicateurs utilisés pour estimer le risque E. coli", "perte d'AUC", dossier, "ecoli_importance.png"))

    courbes = {}
    for lib, p in (("MLP", p_mlp), ("Logistique", p_log)):
        if len(set(y[tst])) > 1:
            fpr, tpr, _ = roc_curve(y[tst], p[tst])
            courbes[lib] = (fpr, tpr, roc_auc_score(y[tst], p[tst]))
    if courbes:
        r.graphiques.append(g.courbes_roc(courbes, "Risque E. coli > 2000 : courbes ROC (test)", dossier, "ecoli_roc.png"))
    pred = p_mlp[tst] >= e_mlp["seuil"]
    mat = np.array([[int(((y[tst] == 0) & ~pred).sum()), int(((y[tst] == 0) & pred).sum())],
                    [int(((y[tst] == 1) & ~pred).sum()), int(((y[tst] == 1) & pred).sum())]])
    r.graphiques.append(g.matrice_confusion(mat, ["Conforme", "Contaminée"], "Risque E. coli : matrice de confusion (test)",
                                            dossier, "ecoli_confusion.png"))
    return r

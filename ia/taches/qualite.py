"""Tâche 4 — risque de contamination bactérienne AVANT le résultat du laboratoire.

Le résultat bactériologique arrive 48 h après le prélèvement. Les mesures instantanées
(turbidité, chlore, température, pluie récente) sont, elles, connues tout de suite :
le classifieur estime la probabilité de contamination pour agir sans attendre."""
from __future__ import annotations

import time
from pathlib import Path

import numpy as np
import pandas as pd
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import (average_precision_score, confusion_matrix, f1_score, fbeta_score, precision_recall_curve, precision_score,
                             recall_score, roc_auc_score, roc_curve)
from sklearn.model_selection import train_test_split
from sklearn.preprocessing import StandardScaler

from .. import explicabilite, graphiques, modeles
from ..config import GRAINE, HYPERPARAMETRES, PART_VALIDATION
from . import ResultatTache

CODE = "MLP_QUALITE"
TYPES_POINT = ["SORTIE_TRAITEMENT", "RESERVOIR", "RESEAU", "DESSALEMENT"]


def caracteristiques(df: pd.DataFrame) -> pd.DataFrame:
    X = pd.DataFrame({
        "ph": df["ph"], "turbidite": np.log1p(df["turbidite_ntu"]), "chlore": df["chlore_mgl"],
        "nitrates": df["nitrates_mgl"], "conductivite": df["conductivite_uscm"] / 1000,
        "temperature": df["temperature_c"], "pluie_3j": df["pluie_3j_mm"],
    }, index=df.index).astype(float)
    for t in TYPES_POINT:
        X["type_" + t] = (df["type_point"] == t).astype(float)
    return X


def regle_metier(df: pd.DataFrame) -> np.ndarray:
    """Pratique actuelle : on s'inquiète si le chlore est trop bas ou l'eau trop trouble."""
    return ((df["chlore_mgl"] < 0.2) | (df["turbidite_ntu"] > 5)).to_numpy().astype(int)


def seuil_f_beta(y, p, beta: float) -> float:
    """Seuil qui maximise le F-bêta : avec bêta = 2, rater une contamination compte 4 fois plus qu'une
    fausse alerte (une rechloration préventive coûte peu, une épidémie beaucoup).
    Plus stable qu'une contrainte stricte de rappel quand la validation ne contient que ~15 cas positifs."""
    precision, rappel, seuils = precision_recall_curve(y, p)
    f = (1 + beta ** 2) * precision * rappel / np.clip(beta ** 2 * precision + rappel, 1e-12, None)
    return float(seuils[int(np.argmax(f[:-1]))])


def entrainer(df_q: pd.DataFrame, dossier: Path) -> ResultatTache:
    hp = HYPERPARAMETRES[CODE]
    t0 = time.time()
    connu = df_q[df_q["contamine"].notna()].reset_index(drop=True)
    attente = df_q[df_q["contamine"].isna()].reset_index(drop=True)
    X, y = caracteristiques(connu).to_numpy("float32"), connu["contamine"].astype(int).to_numpy()

    # analyses indépendantes conditionnellement aux mesures -> découpage aléatoire STRATIFIÉ (classe rare)
    i_app, i_test = train_test_split(np.arange(len(y)), test_size=hp["part_test"], stratify=y, random_state=GRAINE)
    i_fit, i_val = train_test_split(i_app, test_size=PART_VALIDATION, stratify=y[i_app], random_state=GRAINE)
    norm = StandardScaler().fit(X[i_fit])
    poids = {0: len(y[i_fit]) / (2 * (y[i_fit] == 0).sum()), 1: len(y[i_fit]) / (2 * (y[i_fit] == 1).sum())}

    m = modeles.mlp_classification(X.shape[1], **hp)
    h = m.fit(norm.transform(X[i_fit]), y[i_fit], validation_data=(norm.transform(X[i_val]), y[i_val]),
              epochs=hp["epoques_max"], batch_size=hp["lot"], class_weight=poids,
              callbacks=[modeles.arret_precoce(hp["patience"])], verbose=0)
    p_val = m.predict(norm.transform(X[i_val]), verbose=0).ravel()
    p_test = m.predict(norm.transform(X[i_test]), verbose=0).ravel()
    seuil = seuil_f_beta(y[i_val], p_val, hp["beta"])
    alerte = (p_test >= seuil).astype(int)

    lr = LogisticRegression(class_weight="balanced", max_iter=2000).fit(norm.transform(X[i_fit]), y[i_fit])
    p_lr = lr.predict_proba(norm.transform(X[i_test]))[:, 1]
    regle = regle_metier(connu.iloc[i_test])
    yt = y[i_test]

    auc_mlp, auc_lr = float(roc_auc_score(yt, p_test)), float(roc_auc_score(yt, p_lr))
    cm = confusion_matrix(yt, alerte)
    fpr_r = float(((regle == 1) & (yt == 0)).sum() / max((yt == 0).sum(), 1))
    tpr_r = float(recall_score(yt, regle))
    f_m, t_m, _ = roc_curve(yt, p_test)
    f_l, t_l, _ = roc_curve(yt, p_lr)
    figs = [graphiques.courbes_roc({"Réseau de neurones": (f_m, t_m, auc_mlp), "Régression logistique": (f_l, t_l, auc_lr)},
                                   (fpr_r, tpr_r), dossier, "qualite_roc.png"),
            graphiques.matrice_confusion(cm, dossier, "qualite_confusion.png")]
    # Explicabilité : perte d'AUC quand on mélange chaque mesure
    colonnes = list(caracteristiques(connu.head(1)).columns)
    importances = explicabilite.importance_permutation(
        lambda x: m.predict(x, verbose=0).ravel(), norm.transform(X[i_test]), yt,
        lambda yv, pv: 1 - roc_auc_score(yv, pv), explicabilite.groupes_par_prefixe(colonnes, {"type de point": ("type_",)}))
    figs.append(graphiques.importance(importances, "Contamination : importance des mesures (permutation)",
                                      "perte de ROC-AUC quand la mesure est mélangée", dossier, "qualite_importance.png"))
    chemin = str(dossier / "modeles" / "mlp_qualite.keras")
    m.save(chemin)

    previsions = []
    if len(attente):
        p_att = m.predict(norm.transform(caracteristiques(attente).to_numpy("float32")), verbose=0).ravel()
        previsions = [dict(type_prevision="RISQUE_QUALITE", id_objet=int(pt), date_cible=pd.Timestamp(d).date().isoformat(),
                           valeur=round(float(p), 4)) for pt, d, p in zip(attente["id_point"], attente["date_prelevement"], p_att)]

    metriques = {
        "metrique_principale": "ROC-AUC", "valeur_modele": round(auc_mlp, 4),
        "reference": "Régression logistique", "valeur_reference": round(auc_lr, 4),
        "verdict": "Réseau de neurones meilleur que la régression logistique" if auc_mlp > auc_lr
                   else "Régression logistique au moins aussi bonne : relation presque linéaire",
        "pr_auc": round(float(average_precision_score(yt, p_test)), 4),
        "seuil_decision": round(seuil, 4), "critere_seuil": f"F{hp['beta']} maximal sur la validation",
        "f2": round(float(fbeta_score(yt, alerte, beta=2)), 4), "regle_f2": round(float(fbeta_score(yt, regle, beta=2)), 4),
        "precision": round(float(precision_score(yt, alerte, zero_division=0)), 4),
        "rappel": round(float(recall_score(yt, alerte)), 4), "f1": round(float(f1_score(yt, alerte)), 4),
        "matrice_confusion": {"vrais_negatifs": int(cm[0, 0]), "fausses_alertes": int(cm[0, 1]),
                              "contaminations_manquees": int(cm[1, 0]), "contaminations_detectees": int(cm[1, 1])},
        "comparaison_regle_metier": ("Le réseau fait mieux que la règle chlore/turbidité au point de fonctionnement"
                                     if fbeta_score(yt, alerte, beta=2) > fbeta_score(yt, regle, beta=2) else
                                     "La règle chlore/turbidité reste meilleure au point de fonctionnement : "
                                     "l'IA est conservée en COMPLÉMENT (classement des risques), pas en remplacement"),
        "regle_metier": {"precision": round(float(precision_score(yt, regle, zero_division=0)), 4),
                         "rappel": round(tpr_r, 4), "f1": round(float(f1_score(yt, regle)), 4)},
        "taux_contamination_pct": round(float(y.mean() * 100), 2),
        "analyses_en_attente_scorees": len(previsions),
        "importance_variables": importances,
    }
    return ResultatTache(CODE, {**hp, "variables": list(caracteristiques(connu.head(1)).columns)}, metriques,
                         round(time.time() - t0, 1), len(h.history["loss"]), len(i_app), len(i_test), chemin,
                         previsions, [], figs, h.history)

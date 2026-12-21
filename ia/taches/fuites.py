"""Tâche 3 — détection de fuites par MODÈLE DE COMPORTEMENT NORMAL (non supervisé).

Principe : un réseau de neurones apprend ce que DEVRAIENT valoir le débit de nuit, le rendement
et la pression d'un secteur compte tenu du contexte (chaleur, Ramadan, jour de la semaine, demande
facturée). Une fuite produit un écart que le contexte n'explique pas : débit de nuit trop haut,
rendement et pression trop bas. Le modèle ne voit jamais l'étiquette « fuite » ; les fuites
confirmées sur le terrain (distrib.Evenement_Fuite) servent UNIQUEMENT à mesurer la détection.

Pourquoi pas un autoencodeur de reconstruction ? Essayé (voir docs/GUIDE_SOUTENANCE.md) : une fuite
est un décalage COHÉRENT et persistant, facile à reconstruire, alors que le bruit normal ne l'est
pas. L'erreur de reconstruction signalait donc le bruit plutôt que les fuites (ROC-AUC ≈ 0,57).
Ici les grandeurs surveillées sont des SORTIES : le réseau ne peut pas les recopier."""
from __future__ import annotations

import time
from pathlib import Path

import numpy as np
import pandas as pd
from sklearn.metrics import f1_score, precision_score, recall_score, roc_auc_score
from sklearn.preprocessing import StandardScaler

from .. import graphiques, modeles
from ..config import HYPERPARAMETRES, PART_VALIDATION
from ..donnees import date_de_coupure
from . import ResultatTache

CODE = "NBM_FUITES"
SURVEILLEES = ["ratio_debit_nuit", "rendement", "ratio_pression"]
SENS_FUITE = np.array([1.0, -1.0, -1.0])     # une fuite augmente le débit de nuit, baisse rendement et pression


def preparer(df_s: pd.DataFrame) -> pd.DataFrame:
    df = df_s.sort_values(["id_secteur", "date_mesure"]).reset_index(drop=True)
    df["ratio_debit_nuit"] = df["debit_nocturne_min_m3h"] / df["mnf_ref_m3h"]
    df["rendement"] = df["volume_facture_m3"] / df["volume_injecte_m3"]
    df["ratio_pression"] = df["pression_moy_bar"] / df["pression_ref_bar"]
    return df


def contexte(df: pd.DataFrame, codes: list[str]) -> pd.DataFrame:
    """Variables explicatives NON affectées par une fuite (le volume FACTURÉ ne compte pas l'eau perdue)."""
    js, mois = df["jour_semaine"].astype(float), df["date_mesure"].dt.month.astype(float)
    X = pd.DataFrame({
        "temperature": df["temperature_c"].astype(float).fillna(df["temperature_c"].mean()),
        "ramadan": df["est_ramadan"].astype(float), "ferie": df["est_ferie"].astype(float),
        "jour_sin": np.sin(2 * np.pi * js / 7), "jour_cos": np.cos(2 * np.pi * js / 7), "week_end": (js >= 5).astype(float),
        "mois_sin": np.sin(2 * np.pi * mois / 12), "mois_cos": np.cos(2 * np.pi * mois / 12),
        "demande": df["volume_facture_m3"] / df["volume_ref_m3"],
    }, index=df.index)
    for c in codes:
        X["secteur_" + c] = (df["code"] == c).astype(float)
    return X


def score_fuite(residus_std: np.ndarray) -> np.ndarray:
    """Somme des carrés des résidus standardisés, en ne gardant que les écarts dans le sens d'une fuite."""
    return np.sum(np.clip(residus_std * SENS_FUITE, 0, None) ** 2, axis=1)


def evenements(meta: pd.DataFrame, alerte: np.ndarray) -> tuple[int, int, list[int]]:
    """Par épisode de fuite : détecté ? avec quel délai (jours) ?"""
    m = meta.assign(alerte=alerte).sort_values(["id_secteur", "date_mesure"])
    m["episode"] = (m["fuite"].diff().fillna(0) != 0).groupby(m["id_secteur"]).cumsum()
    total, detectes, delais = 0, 0, []
    for _, g in m[m.fuite == 1].groupby(["id_secteur", "episode"]):
        total += 1
        hits = np.where(g["alerte"].to_numpy())[0]
        if len(hits):
            detectes += 1
            delais.append(int(hits[0]))
    return total, detectes, delais


def entrainer(df_s: pd.DataFrame, dossier: Path) -> ResultatTache:
    hp = HYPERPARAMETRES[CODE]
    t0 = time.time()
    df = preparer(df_s)
    codes = sorted(df["code"].unique())
    coupure = date_de_coupure(df["date_mesure"], 1 - hp["part_apprentissage"])
    app = (df["date_mesure"] < coupure).to_numpy()
    test = ~app

    # Cibles normalisées PAR SECTEUR (chaque secteur a son propre rendement « normal », de 70 à 80 %)
    base = df[app].groupby("id_secteur")[SURVEILLEES]
    med, ecart = base.median(), base.std()
    Y = np.column_stack([(df[v] - df["id_secteur"].map(med[v])) / df["id_secteur"].map(ecart[v]) for v in SURVEILLEES]).astype("float32")
    X = contexte(df, codes).to_numpy("float32")
    norm = StandardScaler().fit(X[app])
    Xn = norm.transform(X)

    def ajuster(masque):
        m = modeles.mlp_comportement_normal(X.shape[1], Y.shape[1], **hp)
        ordre = np.where(masque)[0]                                  # ordre chronologique : validation = fin de période
        h = m.fit(Xn[ordre], Y[ordre], validation_split=PART_VALIDATION, epochs=hp["epoques_max"], batch_size=hp["lot"],
                  callbacks=[modeles.arret_precoce(hp["patience"])], verbose=0)
        return m, h

    def scores(m, masque_ref):
        r = Y - m.predict(Xn, verbose=0)
        return score_fuite(r / r[masque_ref].std(axis=0))

    # Apprentissage ROBUSTE sans étiquette : 1er passage, on écarte les jours les plus atypiques
    # (fuites probables), puis on réapprend sur le seul « fonctionnement normal ».
    m, _ = ajuster(app)
    s1 = scores(m, app)
    normal = app & (s1 <= np.percentile(s1[app], 100 - hp["part_ecartee_pct"]))
    m, h = ajuster(normal)
    s_brut = scores(m, normal)
    # Lissage sur 2 jours par secteur : une fuite DURE, un pic de bruit d'un jour non (moins de fausses alertes)
    s = pd.Series(s_brut).groupby(df["id_secteur"].to_numpy()).transform(
        lambda v: v.rolling(hp["lissage_jours"], min_periods=1).mean()).to_numpy()
    seuil = float(np.percentile(s[normal], hp["centile_seuil"]))    # fixé AVANT de regarder le test
    alerte = s > seuil

    yt, at = df.loc[test, "fuite_reelle"].to_numpy(), alerte[test]
    regle = (df["ratio_debit_nuit"] > 1.10).to_numpy()                # pratique courante : seuil fixe sur le débit de nuit
    meta = df[["id_secteur", "code", "date_mesure"]].assign(fuite=df["fuite_reelle"].to_numpy())
    total, detectes, delais = evenements(meta[test], at)
    _, detectes_regle, _ = evenements(meta[test], regle[test])
    f1_m, f1_r = float(f1_score(yt, at)), float(f1_score(yt, regle[test]))

    # fausses alertes de la règle pendant les périodes « difficiles » (chaleur, Ramadan) sans fuite
    difficile = test & (df["fuite_reelle"].to_numpy() == 0) & ((df["temperature_c"].fillna(0) > 25) | (df["est_ramadan"] == 1)).to_numpy()

    # Graphiques : secteur ayant connu le plus de fuites sur la période de test
    sect = df[test].groupby("code")["fuite_reelle"].sum().idxmax()
    sel = (df["code"] == sect).to_numpy() & test
    ms = df[sel].reset_index(drop=True)
    periodes, debut = [], None
    for d, f in zip(ms.date_mesure, ms.fuite_reelle):
        if f and debut is None:
            debut = d
        if not f and debut is not None:
            periodes.append((debut, d)); debut = None
    if debut is not None:
        periodes.append((debut, ms.date_mesure.iloc[-1]))
    figs = [graphiques.chronologie_fuites(ms.date_mesure, ms.ratio_debit_nuit.to_numpy(), periodes, alerte[sel],
                                          f"Secteur {sect} — fuites réelles et détections (période de test)", dossier, "fuites_chronologie.png"),
            graphiques.distribution_erreurs(s[test][yt == 0] + 1e-4, s[test][yt == 1] + 1e-4, seuil, dossier, "fuites_distribution.png")]
    chemin = str(dossier / "modeles" / "comportement_normal_fuites.keras")
    m.save(chemin)

    sorties = [dict(id_secteur=int(i), date_mesure=pd.Timestamp(d).date().isoformat(), score=round(float(v), 6), seuil=round(seuil, 6))
               for i, d, v in zip(df["id_secteur"], df["date_mesure"], s)]
    metriques = {
        "metrique_principale": "F1 (jours de fuite)", "valeur_modele": round(f1_m, 4),
        "reference": "Règle fixe : débit de nuit > 110 %", "valeur_reference": round(f1_r, 4),
        "verdict": "Réseau meilleur que la règle fixe" if f1_m > f1_r else "Règle fixe au moins aussi bonne",
        "precision": round(float(precision_score(yt, at, zero_division=0)), 4),
        "rappel": round(float(recall_score(yt, at)), 4),
        "roc_auc": round(float(roc_auc_score(yt, s[test])), 4),
        "regle_precision": round(float(precision_score(yt, regle[test], zero_division=0)), 4),
        "regle_rappel": round(float(recall_score(yt, regle[test])), 4),
        "fausses_alertes_chaleur_ramadan": {"regle": int((regle & difficile).sum()), "reseau": int((alerte & difficile).sum()),
                                            "jours_concernes": int(difficile.sum())},
        "episodes_fuite_test": total, "episodes_detectes": detectes, "episodes_detectes_regle": detectes_regle,
        "delai_detection_moyen_j": round(float(np.mean(delais)), 2) if delais else None,
        "seuil_score": round(seuil, 4), "centile_seuil": hp["centile_seuil"],
        "jours_test": int(test.sum()), "jours_fuite_test": int(yt.sum()),
        "periode_test_debut": pd.Timestamp(coupure).date().isoformat(),
    }
    return ResultatTache(CODE, {**hp, "contexte": list(contexte(df.head(1), codes).columns), "cibles": SURVEILLEES},
                         metriques, round(time.time() - t0, 1), len(h.history["loss"]), int(normal.sum()), int(test.sum()),
                         chemin, [], sorties, figs, h.history)

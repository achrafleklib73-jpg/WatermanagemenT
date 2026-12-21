"""5.1 — Traçage de la source d'une pollution détectée.

Problème : très peu d'épisodes réels étiquetés (une cinquantaine sur deux ans). Solution : augmentation de
données guidée par la physique. On génère des milliers d'empreintes synthétiques à partir des signatures des
sources (terrain.Signature_Source), de la loi d'atténuation (terrain.fn_Attenuation), de la dilution par le
débit et d'un bruit tiré des écarts RÉELS des jours normaux. Le réseau apprend sur ces exemples et il est
évalué uniquement sur les vraies anomalies détectées, contre la similarité cosinus (T-SQL)."""
from __future__ import annotations

import time

import numpy as np
import pandas as pd

from .. import graphiques as g
from ..config import CODES_GRANDEURS, GRAINE, HYPERPARAMETRES
from ..modeles import arret_precoce, fixer_graines, mlp_classification
from . import ResultatTache, sauver_modele, verdict


def referentiel(donnees: dict):
    sig = donnees["signatures"]
    ref = donnees["reference"]
    param = ref[ref["type_ligne"] == "PARAMETRE"].set_index("code")["valeur"].astype(float)
    points = ref[(ref["type_ligne"] == "POINT") & ref["pk_km"].notna()][["code", "type_point", "pk_km"]].set_index("code")
    sources = sig.drop_duplicates("source")[["source", "pk_source"]].sort_values("pk_source").reset_index(drop=True)
    # matrice des apports (source x 7 grandeurs) et échelle commune (apport absolu maximal, comme en T-SQL)
    pivot = sig.pivot_table(index="source", columns="parametre", values="apport", aggfunc="sum").reindex(sources["source"])
    A = pivot.reindex(columns=CODES_GRANDEURS).fillna(0).to_numpy(dtype="float64")
    echelle = sig.groupby("parametre")["apport"].apply(lambda v: v.abs().max()).reindex(CODES_GRANDEURS).fillna(1).to_numpy()
    return sources, A, echelle, points, param


def attenuation(distance, retenue, param) -> np.ndarray:
    return np.exp(-np.asarray(distance) / param["LONGUEUR_ATTENUATION_KM"]) * np.where(retenue, param["FACTEUR_DILUTION_RETENUE"], 1.0)


def entrees(ecarts: np.ndarray, pk: np.ndarray, echelle: np.ndarray) -> np.ndarray:
    """Empreinte normalisée en direction (norme 1) + intensité relative (log) + position du point."""
    e = ecarts / echelle
    norme = np.linalg.norm(e, axis=1, keepdims=True) + 1e-9
    return np.column_stack([e / norme, np.log1p(norme[:, 0] * 100), np.asarray(pk) / 200.0]).astype("float32")


def generer(n: int, sources, A, echelle, points, param, residus, rng) -> tuple[np.ndarray, np.ndarray]:
    """Empreintes synthétiques : apport x intensité x atténuation x étalement / dilution + bruit réel."""
    pts = points[points["type_point"].isin(["RIVIERE", "RETENUE", "CAPTAGE"])]
    X, y = [], []
    while len(y) < n:
        k = rng.integers(len(sources))
        aval = pts[pts["pk_km"] > sources.at[k, "pk_source"]]
        if aval.empty:
            continue
        p = aval.iloc[rng.integers(len(aval))]
        dist = p["pk_km"] - sources.at[k, "pk_source"]
        att = attenuation(dist, p["type_point"] in ("RETENUE", "CAPTAGE") and sources.at[k, "pk_source"] < 190, param)
        intensite = rng.uniform(0.6, 2.7)
        etalement = rng.choice([1.0, 1.0, 0.6, 0.35])
        dilution = 1 + 0.03 * rng.exponential(12)
        signal = A[k] * intensite * att * etalement / dilution
        bruit = residus[rng.integers(len(residus))]
        X.append(entrees((signal + bruit)[None, :], [p["pk_km"]], echelle)[0])
        y.append(k)
    return np.asarray(X), np.asarray(y)


def masque_amont(pk_points: np.ndarray, sources) -> np.ndarray:
    return (sources["pk_source"].to_numpy()[None, :] < np.asarray(pk_points)[:, None]).astype(float)


def cosinus(ecarts: np.ndarray, pk_points, sources, A, echelle) -> np.ndarray:
    """Réplique de terrain.fn_TracerParEmpreinte : similarité cosinus sur les grandeurs observées, sources amont."""
    e = np.nan_to_num(ecarts / echelle)
    S = A / echelle
    sim = (e @ S.T) / (np.linalg.norm(e, axis=1, keepdims=True) * np.linalg.norm(S, axis=1)[None, :] + 1e-12)
    return np.where(masque_amont(pk_points, sources) > 0, sim, -np.inf)


def executer(donnees: dict, dossier, contexte: dict) -> ResultatTache:
    hp = HYPERPARAMETRES["MLP_TRACAGE"]
    rng = np.random.default_rng(GRAINE)
    sources, A, echelle, points, param = referentiel(donnees)
    residus = contexte["residus_normaux"]

    X, y = generer(hp["nb_exemples_synthetiques"], sources, A, echelle, points, param, residus, rng)
    Xv, yv = generer(hp["nb_exemples_synthetiques"] // 5, sources, A, echelle, points, param, residus, rng)
    fixer_graines()
    t0 = time.time()
    modele = mlp_classification(X.shape[1], len(sources), hp["couches"], hp["taux_apprentissage"], hp["dropout"], nom="tracage")
    h = modele.fit(X, y, validation_data=(Xv, yv), epochs=hp["epoques_max"], batch_size=hp["lot"],
                   callbacks=arret_precoce(hp["patience"]), verbose=0)
    duree = time.time() - t0

    # ---- évaluation sur les VRAIES anomalies détectées par le modèle de comportement normal
    an = contexte["anomalies_pollution"].copy()
    ev = contexte["fenetres_pollution"]
    debut_test = contexte["debut_test"]
    E = an[CODES_GRANDEURS].to_numpy(dtype="float64")
    proba = modele.predict(entrees(E, an["pk"].to_numpy(), echelle), verbose=0) * masque_amont(an["pk"].to_numpy(), sources)
    proba = proba / proba.sum(axis=1, keepdims=True).clip(1e-9)
    sim = cosinus(E, an["pk"].to_numpy(), sources, A, echelle)

    def vraie_source(row):
        f = ev[(ev["point"] == row["point"]) & (ev["debut_passage"] <= row["date"]) & (ev["fin_passage"] + pd.Timedelta(days=1) >= row["date"])]
        return f.sort_values("attenuation", ascending=False)["source"].iloc[0] if len(f) else None

    an["vraie"] = an.apply(vraie_source, axis=1)
    an["ia"] = sources["source"].to_numpy()[proba.argmax(axis=1)]
    an["ia_proba"] = proba.max(axis=1)
    an["cosinus"] = sources["source"].to_numpy()[np.argmax(sim, axis=1)]
    an["top2_ia"] = [row["vraie"] in sources["source"].to_numpy()[np.argsort(-proba[i])[:2]] for i, (_, row) in enumerate(an.iterrows())]
    eval_ = an[an["vraie"].notna()]
    tests = eval_[eval_["date"] >= debut_test]
    acc = lambda d, c: float((d[c] == d["vraie"]).mean()) if len(d) else float("nan")  # noqa: E731

    # évaluation principale : TOUS les jours de passage réels d'un panache à une sonde (signaux faibles compris),
    # sur l'historique complet. Le réseau n'a vu AUCUNE donnée réelle étiquetée : tout est hors apprentissage.
    tous = contexte["ecarts_tous"]
    lignes = []
    for _, f in ev[(ev["attenuation"] >= 0.05) & ev["point"].isin(tous["point"].unique())].iterrows():
        jours = tous[(tous["point"] == f["point"]) & (tous["date"] >= f["debut_passage"]) & (tous["date"] <= f["fin_passage"])]
        lignes.append(jours.assign(vraie=f["source"]))
    passages = pd.concat(lignes).drop_duplicates(["point", "date"], keep=False) if lignes else tous.head(0).assign(vraie=None)
    Ep = passages[CODES_GRANDEURS].to_numpy(dtype="float64")
    pp = modele.predict(entrees(Ep, passages["pk"].to_numpy(), echelle), verbose=0) * masque_amont(passages["pk"].to_numpy(), sources)
    passages = passages.assign(ia=sources["source"].to_numpy()[pp.argmax(axis=1)],
                               cosinus=sources["source"].to_numpy()[np.argmax(cosinus(Ep, passages["pk"].to_numpy(), sources, A, echelle), axis=1)])
    m = dict(
        metrique_principale="Bonne source du premier coup, sur tous les passages réels de panache",
        valeur_modele=round(acc(passages, "ia"), 3), reference="Similarité cosinus (T-SQL)", valeur_reference=round(acc(passages, "cosinus"), 3),
        verdict=verdict(acc(passages, "ia"), acc(passages, "cosinus"), plus_petit_meilleur=False, nom_ref="la similarité cosinus"),
        jours_de_passage_evalues=int(len(passages)),
        anomalies_detectees=dict(n=int(len(eval_)), ia=round(acc(eval_, "ia"), 3), cosinus=round(acc(eval_, "cosinus"), 3),
                                 top2_ia=round(float(eval_["top2_ia"].mean()), 3) if len(eval_) else None),
        periode_test=dict(n=int(len(tests)), ia=round(acc(tests, "ia"), 3), cosinus=round(acc(tests, "cosinus"), 3)),
        par_source={s_: dict(n=int(len(d_)), ia=round(acc(d_, "ia"), 3), cosinus=round(acc(d_, "cosinus"), 3))
                    for s_, d_ in passages.groupby("vraie")},
        exactitude_synthetique_validation=round(float(max(h.history["val_accuracy"])), 3),
        exemples_synthetiques=int(len(y)),
    )
    eval_ = passages
    r = ResultatTache("MLP_TRACAGE", hp, m, duree_s=round(duree, 1), nb_epoques=len(h.history["loss"]), nb_app=int(len(y)),
                      nb_test=int(len(passages)), historique=h.history)
    r.fichier_modele = sauver_modele(modele, dossier, "MLP_TRACAGE")

    for i, (_, row) in enumerate(an.iterrows()):
        if row["date"] < debut_test:
            continue
        for rang, k in enumerate(np.argsort(-proba[i])[:3], start=1):
            if proba[i, k] <= 0:
                break
            r.tracages.append(dict(point=row["point"], date_detection=row["date"].date().isoformat(), source=sources.at[k, "source"],
                                   probabilite=round(float(proba[i, k]), 4), rang=rang))

    noms = list(sources["source"])
    mat = pd.crosstab(pd.Categorical(eval_["vraie"], noms), pd.Categorical(eval_["ia"], noms), dropna=False).to_numpy()
    r.graphiques.append(g.matrice_confusion(mat, noms, "Traçage IA : source réelle vs source prédite", dossier, "tracage_confusion.png"))
    r.graphiques.append(g.comparaison_methodes(["Réseau de traçage (IA)", "Similarité cosinus (T-SQL)"],
                                               [m["valeur_modele"], m["valeur_reference"]],
                                               "Bonne source identifiée du premier coup (passages réels)", "exactitude",
                                               dossier, "tracage_comparaison.png", plus_grand_meilleur=True))
    return r

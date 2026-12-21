"""Tâche 1 — prévision de la consommation J+1 par zone (MLP) comparée à 3 références."""
from __future__ import annotations

import time
from datetime import timedelta
from pathlib import Path

import numpy as np
import pandas as pd
from sklearn.linear_model import Ridge
from sklearn.metrics import mean_absolute_error, r2_score
from sklearn.preprocessing import StandardScaler

from .. import explicabilite, graphiques, modeles
from ..config import HYPERPARAMETRES, PART_TEST, PART_VALIDATION
from ..donnees import date_de_coupure
from . import ResultatTache

TYPES_ZONE = ["Urbaine", "Agricole", "Industrielle"]
CODE = "MLP_CONSO"


def mape(reel, prevu) -> float:
    reel, prevu = np.asarray(reel, float), np.asarray(prevu, float)
    return float(np.mean(np.abs(prevu - reel) / reel) * 100)


def caracteristiques(df: pd.DataFrame) -> pd.DataFrame:
    """Variables explicatives ; les volumes sont rapportés au besoin de référence de la zone."""
    ref = df["besoin_ref_m3_jour"].astype(float)
    js, mois = df["jour_semaine"].astype(float), df["mois"].astype(float)
    X = pd.DataFrame({
        "temperature": df["temp_moy"].astype(float), "pluie": df["pluie_moy"].astype(float),
        "jour_sin": np.sin(2 * np.pi * js / 7), "jour_cos": np.cos(2 * np.pi * js / 7),
        "week_end": (js >= 5).astype(float),
        "mois_sin": np.sin(2 * np.pi * mois / 12), "mois_cos": np.cos(2 * np.pi * mois / 12),
        "ferie": df["est_ferie"].astype(float), "ramadan": df["est_ramadan"].astype(float),
        "conso_j1": df["conso_j1"].astype(float) / ref, "conso_j7": df["conso_j7"].astype(float) / ref,
        "conso_moy7": df["conso_moy7"].astype(float) / ref,
    }, index=df.index)
    for t in TYPES_ZONE:
        X["type_" + t] = (df["type_zone"] == t).astype(float)
    return X


def validation_croisee_temporelle(df: pd.DataFrame, X: np.ndarray, y: np.ndarray, hp: dict,
                                  origines=(0.50, 0.65, 0.80), duree=0.15) -> dict:
    """Validation croisée à origine glissante : on apprend sur le passé jusqu'à une date, on teste sur la
    période qui suit, puis on recommence plus tard. Un seul découpage peut être chanceux ; trois, beaucoup moins."""
    dates = np.sort(df["date_conso"].unique())
    plis = []
    for o in origines:
        debut, fin = dates[int(len(dates) * o)], dates[min(int(len(dates) * (o + duree)), len(dates) - 1)]
        app = (df["date_conso"] < debut).to_numpy()
        tst = ((df["date_conso"] >= debut) & (df["date_conso"] < fin)).to_numpy()
        norm = StandardScaler().fit(X[app])
        m = modeles.mlp_regression(X.shape[1], **hp)
        m.fit(norm.transform(X[app]), y[app], validation_split=PART_VALIDATION, epochs=hp["epoques_max"], batch_size=hp["lot"],
              callbacks=[modeles.arret_precoce(hp["patience"])], verbose=0)
        p_mlp = m.predict(norm.transform(X[tst]), verbose=0).ravel()
        p_ridge = Ridge(alpha=1.0).fit(norm.transform(X[app]), y[app]).predict(norm.transform(X[tst]))
        plis.append({"debut_test": pd.Timestamp(debut).date().isoformat(), "mape_mlp": round(mape(y[tst], p_mlp), 3),
                     "mape_ridge": round(mape(y[tst], p_ridge), 3)})
    v_m, v_r = [p["mape_mlp"] for p in plis], [p["mape_ridge"] for p in plis]
    return {"plis": plis, "mape_mlp_moyenne": round(float(np.mean(v_m)), 3), "mape_mlp_ecart_type": round(float(np.std(v_m)), 3),
            "mape_ridge_moyenne": round(float(np.mean(v_r)), 3), "mlp_meilleur_sur_tous_les_plis": all(a < b for a, b in zip(v_m, v_r))}


def entrainer(df_c: pd.DataFrame, calendrier: pd.DataFrame, dossier: Path) -> ResultatTache:
    hp = HYPERPARAMETRES[CODE]
    t0 = time.time()
    df = (df_c.dropna(subset=["conso_j1", "conso_j7", "conso_moy7", "temp_moy"])
              .sort_values(["date_conso", "id_zone"]).reset_index(drop=True))
    X = caracteristiques(df).to_numpy("float32")
    y = (df["volume_m3"] / df["besoin_ref_m3_jour"]).to_numpy("float32")

    coupure = date_de_coupure(df["date_conso"], PART_TEST)
    app = (df["date_conso"] < coupure).to_numpy()
    test = ~app
    norm = StandardScaler().fit(X[app])

    modele = modeles.mlp_regression(X.shape[1], **hp)
    h = modele.fit(norm.transform(X[app]), y[app], validation_split=PART_VALIDATION, epochs=hp["epoques_max"],
                   batch_size=hp["lot"], callbacks=[modeles.arret_precoce(hp["patience"])], verbose=0)

    ref_test = df.loc[test, "besoin_ref_m3_jour"].to_numpy(float)
    reel = df.loc[test, "volume_m3"].to_numpy(float)
    prevu = modele.predict(norm.transform(X[test]), verbose=0).ravel() * ref_test

    # Références : naïve (J-1), saisonnière (J-7), régression linéaire régularisée (mêmes variables)
    ridge = Ridge(alpha=1.0).fit(norm.transform(X[app]), y[app])
    prevu_ridge = ridge.predict(norm.transform(X[test])) * ref_test
    naif, saison = df.loc[test, "conso_j1"].to_numpy(float), df.loc[test, "conso_j7"].to_numpy(float)
    scores = {"Réseau de neurones (MLP)": mape(reel, prevu), "Régression linéaire (Ridge)": mape(reel, prevu_ridge),
              "Saisonnière (J-7)": mape(reel, saison), "Naïve (J-1)": mape(reel, naif)}
    meilleure_ref = min((k for k in scores if not k.startswith("Réseau")), key=scores.get)

    # Intervalle de prévision à 90 % : quantiles de l'erreur relative sur la validation (fin de l'apprentissage)
    n_app = int(app.sum())
    idx_val = np.arange(int(n_app * (1 - PART_VALIDATION)), n_app)
    ref_app = df.loc[app, "besoin_ref_m3_jour"].to_numpy(float)
    rel = (y[app][idx_val] * ref_app[idx_val]) / (modele.predict(norm.transform(X[app][idx_val]), verbose=0).ravel() * ref_app[idx_val]) - 1
    q_bas, q_haut = np.quantile(rel, [0.05, 0.95])
    couverture = float(np.mean((reel >= prevu * (1 + q_bas)) & (reel <= prevu * (1 + q_haut))) * 100)

    res = df.loc[test, ["id_zone", "nom_zone", "date_conso", "volume_m3"]].assign(prevu=prevu, naif=naif)
    par_zone = (res.assign(err=np.abs(res.prevu - res.volume_m3) / res.volume_m3 * 100,
                           err_naif=np.abs(res.naif - res.volume_m3) / res.volume_m3 * 100)
                   .groupby("nom_zone")[["err", "err_naif"]].mean().round(2))

    # Graphiques
    zone = df.loc[df.type_zone == "Urbaine"].sort_values("besoin_ref_m3_jour").iloc[-1]["id_zone"]
    r = res[res.id_zone == zone]
    figs = [
        graphiques.reel_vs_prevu(r.date_conso, r.volume_m3, r.prevu, f"Consommation quotidienne — {r.nom_zone.iloc[0]} (période de test)",
                                 "m³ / jour", dossier, "conso_reel_vs_prevu.png", bande=(r.prevu * (1 + q_bas), r.prevu * (1 + q_haut))),
        graphiques.comparaison_methodes(list(scores), list(scores.values()), "Erreur moyenne de prévision de la consommation (MAPE)",
                                        "% d'erreur (plus bas = meilleur)", dossier, "conso_comparaison.png"),
    ]
    chemin_modele = str(dossier / "modeles" / "mlp_consommation.keras")
    modele.save(chemin_modele)

    # Prévision du lendemain pour chaque zone
    date_cible = df_c["date_conso"].max() + timedelta(days=1)
    cal = calendrier.set_index("date_jour")
    lignes = []
    for z, g in df_c.sort_values("date_conso").groupby("id_zone"):
        s = g.set_index("date_conso")["volume_m3"]
        d = g.iloc[-1]
        jour = cal.loc[date_cible] if date_cible in cal.index else None
        lignes.append(dict(id_zone=z, type_zone=d["type_zone"], besoin_ref_m3_jour=d["besoin_ref_m3_jour"],
                           temp_moy=d["temp_moy"], pluie_moy=d["pluie_moy"],   # météo J+1 : à remplacer par le bulletin
                           jour_semaine=date_cible.weekday(), mois=date_cible.month,
                           est_ferie=int(jour["est_ferie"]) if jour is not None else 0,
                           est_ramadan=int(jour["est_ramadan"]) if jour is not None else 0,
                           conso_j1=s.iloc[-1], conso_j7=s.get(date_cible - timedelta(days=7), s.iloc[-7]),
                           conso_moy7=s.iloc[-7:].mean()))
    futur = pd.DataFrame(lignes)
    v = modele.predict(norm.transform(caracteristiques(futur).to_numpy("float32")), verbose=0).ravel() * futur["besoin_ref_m3_jour"].to_numpy(float)
    previsions = [dict(type_prevision="CONSOMMATION", id_objet=int(z), date_cible=date_cible.date().isoformat(),
                       valeur=round(float(x), 2), borne_basse=round(float(x * (1 + q_bas)), 2), borne_haute=round(float(x * (1 + q_haut)), 2))
                  for z, x in zip(futur["id_zone"], v)]
    # Rétro-prévisions de la période de test : confrontées au réel dans la base (ia.vw_PrevisionsVsReel)
    # et socle de la surveillance de dérive (ia.vw_DeriveModeles)
    previsions += [dict(type_prevision="CONSOMMATION", id_objet=int(z), date_cible=pd.Timestamp(d).date().isoformat(),
                        valeur=round(float(x), 2), borne_basse=round(float(x * (1 + q_bas)), 2), borne_haute=round(float(x * (1 + q_haut)), 2))
                   for z, d, x in zip(res["id_zone"], res["date_conso"], res["prevu"])]

    # Explicabilité : quelles variables le réseau utilise-t-il vraiment ?
    colonnes = list(caracteristiques(df.head(1)).columns)
    groupes = explicabilite.groupes_par_prefixe(colonnes, {
        "jour de la semaine": ("jour_", "week_end"), "saison (mois)": ("mois_",), "type de zone": ("type_",)})
    Xt = norm.transform(X[test])
    importances = explicabilite.importance_permutation(
        lambda x: modele.predict(x, verbose=0).ravel() * ref_test, Xt, reel, mape, groupes)
    figs.append(graphiques.importance(importances, "Consommation : importance des variables (permutation)",
                                      "hausse de la MAPE quand la variable est mélangée (points)", dossier, "conso_importance.png"))

    m = scores["Réseau de neurones (MLP)"]
    metriques = {
        "metrique_principale": "MAPE (%)", "valeur_modele": round(m, 3),
        "reference": meilleure_ref, "valeur_reference": round(scores[meilleure_ref], 3),
        "verdict": "MLP meilleur que toutes les références" if m < scores[meilleure_ref]
                   else f"{meilleure_ref} au moins aussi bonne que le MLP",
        "gain_vs_naif_pct": round((1 - m / scores["Naïve (J-1)"]) * 100, 1),
        "mape_par_methode": {k: round(v, 3) for k, v in scores.items()},
        "r2": round(float(r2_score(reel, prevu)), 4), "mae_m3": round(float(mean_absolute_error(reel, prevu)), 1),
        "intervalle_90": {"quantile_bas": round(float(q_bas), 4), "quantile_haut": round(float(q_haut), 4),
                          "couverture_test_pct": round(couverture, 1)},
        "mape_par_zone": par_zone["err"].to_dict(), "mape_naif_par_zone": par_zone["err_naif"].to_dict(),
        "periode_test_debut": pd.Timestamp(coupure).date().isoformat(),
        "importance_variables": importances,
        "validation_croisee": validation_croisee_temporelle(df, X, y, hp),
        "mape_reference_derive": round(m, 3),            # lu par ia.vw_DeriveModeles
    }
    return ResultatTache(CODE, {**hp, "variables": list(caracteristiques(df.head(1)).columns)}, metriques,
                         round(time.time() - t0, 1), len(h.history["loss"]), int(app.sum()), int(test.sum()),
                         chemin_modele, previsions, [], figs, h.history)

"""Tâche 5 — prévision PROBABILISTE de la consommation de J+1 à J+7 (Transformer, quantiles 10/50/90).

État de l'art (voir docs/ETAT_DE_L_ART.md) :
- les Transformers ont réduit d'environ 15 % l'erreur absolue par rapport aux LSTM sur 10 secteurs
  de distribution italiens (prévision à 24 h, 2024) ;
- la prévision multi-pas est encore peu explorée (Hao, Cominola, Castelletti, 2024) ;
- la régression quantile donne directement des prévisions probabilistes (Papacharalampous et
  Langousis, 2021 ; mémoire TU Delft, 2024) — utiles pour dimensionner le dessalement avec une marge.
Références comparées : saisonnière (même jour la semaine précédente) et régression Ridge multi-sorties."""
from __future__ import annotations

import time
from datetime import timedelta
from pathlib import Path

import numpy as np
import pandas as pd
from sklearn.linear_model import Ridge

from .. import graphiques, modeles
from ..config import HYPERPARAMETRES, PART_TEST, PART_VALIDATION
from ..donnees import date_de_coupure
from . import ResultatTache

CODE = "TRANSFO_CONSO_7J"
TYPES_ZONE = ["Urbaine", "Agricole", "Industrielle"]


def calendrier_jour(dates: pd.Series, cal: pd.DataFrame) -> np.ndarray:
    """5 variables connues à l'avance pour chaque jour à prévoir : jour (sin, cos), week-end, férié, Ramadan."""
    d = pd.to_datetime(pd.Series(dates)).reset_index(drop=True)
    c = cal.reindex(d.to_numpy())
    js = d.dt.weekday.to_numpy()
    return np.column_stack([np.sin(2 * np.pi * js / 7), np.cos(2 * np.pi * js / 7), (js >= 5).astype(float),
                            c["est_ferie"].fillna(0).to_numpy(float), c["est_ramadan"].fillna(0).to_numpy(float)])


def variables_zone(g: pd.DataFrame, type_zone: str) -> np.ndarray:
    """12 variables par jour d'historique : consommation normalisée, météo, calendrier, type de zone."""
    js, mois = g["jour_semaine"].to_numpy(float), g["mois"].to_numpy(float)
    ratio = (g["volume_m3"] / g["besoin_ref_m3_jour"]).to_numpy(float)
    temp = g["temp_moy"].fillna(g["temp_moy"].mean()).to_numpy(float)
    pluie = g["pluie_moy"].fillna(0).to_numpy(float)
    base = np.column_stack([ratio, (temp - 18) / 8, pluie / 10, np.sin(2 * np.pi * js / 7), np.cos(2 * np.pi * js / 7),
                            g["est_ferie"].to_numpy(float), g["est_ramadan"].to_numpy(float),
                            np.sin(2 * np.pi * mois / 12), np.cos(2 * np.pi * mois / 12)])
    statique = np.tile([float(type_zone == t) for t in TYPES_ZONE], (len(g), 1))
    return np.hstack([base, statique]).astype("float32")


def echantillons(df_c: pd.DataFrame, cal: pd.DataFrame, L: int, H: int):
    Xh, Xf, Y, meta = [], [], [], []
    for z, g in df_c.sort_values("date_conso").groupby("id_zone"):
        g = g.reset_index(drop=True)
        v = variables_zone(g, g["type_zone"].iloc[0])
        futur = calendrier_jour(g["date_conso"], cal)
        ratio = v[:, 0]
        for t in range(L - 1, len(g) - H):
            Xh.append(v[t - L + 1: t + 1])
            Xf.append(futur[t + 1: t + H + 1].ravel())
            Y.append(ratio[t + 1: t + H + 1])
            meta.append((z, g.loc[t + 1, "date_conso"], g.loc[t + H, "date_conso"], ratio[t], ratio[t - 6: t + 1].copy(),
                         float(g["besoin_ref_m3_jour"].iloc[0])))
    meta = pd.DataFrame(meta, columns=["id_zone", "premier_jour", "dernier_jour", "ratio_t", "semaine_passee", "besoin_ref"])
    return np.array(Xh, "float32"), np.array(Xf, "float32"), np.array(Y, "float32"), meta


def mape_h(y, p) -> np.ndarray:
    return np.mean(np.abs(p - y) / y, axis=0) * 100


def entrainer(df_c: pd.DataFrame, calendrier: pd.DataFrame, dossier: Path) -> ResultatTache:
    hp = HYPERPARAMETRES[CODE]
    L, H = hp["fenetre"], hp["horizon"]
    t0 = time.time()
    cal = calendrier.set_index("date_jour")
    df = df_c.sort_values(["id_zone", "date_conso"]).reset_index(drop=True)
    Xh, Xf, Y, meta = echantillons(df, cal, L, H)

    coupure = date_de_coupure(df["date_conso"], PART_TEST)
    app = (meta["dernier_jour"] < coupure).to_numpy()            # aucune cible d'apprentissage dans la période de test
    test = (meta["premier_jour"] >= coupure).to_numpy()
    idx = np.where(app)[0]
    idx = idx[np.argsort(meta.loc[idx, "premier_jour"].to_numpy(), kind="stable")]
    n_val = int(len(idx) * PART_VALIDATION)
    i_fit, i_val = idx[:-n_val], idx[-n_val:]

    m = modeles.transformer_quantiles(nb_variables=Xh.shape[2], nb_futur=Xf.shape[1], **hp)
    h = m.fit([Xh[i_fit], Xf[i_fit]], Y[i_fit], validation_data=([Xh[i_val], Xf[i_val]], Y[i_val]),
              epochs=hp["epoques_max"], batch_size=hp["lot"], callbacks=[modeles.arret_precoce(hp["patience"])], verbose=0)

    q = m.predict([Xh[test], Xf[test]], verbose=0)               # (n, 7, 3)
    yt = Y[test]
    # Références : saisonnière (même jour de la semaine précédente) et Ridge multi-sorties (mêmes entrées)
    saison = np.stack(meta.loc[test, "semaine_passee"].to_numpy())          # ratio[t-6 .. t] = J+1-7 .. J+7-7
    ridge = Ridge(alpha=1.0).fit(np.hstack([Xh[app].reshape(app.sum(), -1), Xf[app]]), Y[app])
    p_ridge = ridge.predict(np.hstack([Xh[test].reshape(test.sum(), -1), Xf[test]]))

    mape_modele, mape_saison, mape_ridge = mape_h(yt, q[..., 1]), mape_h(yt, saison), mape_h(yt, p_ridge)
    couverture = float(np.mean((yt >= q[..., 0]) & (yt <= q[..., 2])) * 100)
    largeur = float(np.mean((q[..., 2] - q[..., 0]) / q[..., 1]) * 100)
    pinball = float(modeles.perte_pinball(yt, q).numpy())
    refs = {"Saisonnière (J-7)": float(mape_saison.mean()), "Ridge multi-sorties": float(mape_ridge.mean())}
    meilleure = min(refs, key=refs.get)
    m_moy = float(mape_modele.mean())

    # Prévision des 7 prochains jours pour chaque zone
    derniere = df["date_conso"].max()
    dates_futures = pd.Series(pd.date_range(derniere + timedelta(days=1), periods=H))
    cal_futur = calendrier_jour(dates_futures, cal).ravel()
    previsions, eventail_zone = [], None
    for z, g in df.groupby("id_zone"):
        g = g.reset_index(drop=True)
        v = variables_zone(g, g["type_zone"].iloc[0])[-L:]
        p = m.predict([v[None], cal_futur[None]], verbose=0)[0] * float(g["besoin_ref_m3_jour"].iloc[0])
        for j, d in enumerate(dates_futures):
            previsions.append(dict(type_prevision="CONSO_7J", id_objet=int(z), date_cible=d.date().isoformat(),
                                   valeur=round(float(p[j, 1]), 2), borne_basse=round(float(p[j, 0]), 2), borne_haute=round(float(p[j, 2]), 2)))
        if g["type_zone"].iloc[0] == "Urbaine" and (eventail_zone is None or g["besoin_ref_m3_jour"].iloc[0] > eventail_zone[0]):
            eventail_zone = (g["besoin_ref_m3_jour"].iloc[0], g, p)

    _, gz, pz = eventail_zone
    hist = gz.tail(60)
    figs = [graphiques.eventail(hist["date_conso"], hist["volume_m3"], dates_futures, pz[:, 0], pz[:, 1], pz[:, 2],
                                f"Prévision probabiliste à 7 jours — {gz['nom_zone'].iloc[0]}", "m³ / jour", dossier, "horizon_eventail.png"),
            graphiques.erreurs_par_horizon({"Transformer (médiane)": mape_modele.tolist(), "Ridge multi-sorties": mape_ridge.tolist(),
                                            "Saisonnière (J-7)": mape_saison.tolist()},
                                           "Erreur selon l'horizon de prévision (test)", dossier, "horizon_erreurs.png")]
    chemin = str(dossier / "modeles" / "transformer_conso_7j.keras")
    m.save(chemin)

    metriques = {
        "metrique_principale": "MAPE médiane J+1..J+7 (%)", "valeur_modele": round(m_moy, 3),
        "reference": meilleure, "valeur_reference": round(refs[meilleure], 3),
        "verdict": "Transformer meilleur que les références" if m_moy < refs[meilleure] else f"{meilleure} au moins aussi bonne",
        "mape_par_horizon": {f"J+{i + 1}": round(float(x), 3) for i, x in enumerate(mape_modele)},
        "mape_reference_par_horizon": {k: [round(float(x), 3) for x in v] for k, v in
                                       {"Saisonnière (J-7)": mape_saison, "Ridge multi-sorties": mape_ridge}.items()},
        "couverture_10_90_pct": round(couverture, 1), "couverture_visee_pct": 80.0,
        "largeur_moyenne_intervalle_pct": round(largeur, 1), "perte_pinball": round(pinball, 5),
        "mape_reference_derive": round(float(mape_modele[0]), 3),
        "periode_test_debut": pd.Timestamp(coupure).date().isoformat(),
    }
    return ResultatTache(CODE, hp, metriques, round(time.time() - t0, 1), len(h.history["loss"]), len(i_fit), int(test.sum()),
                         chemin, previsions, [], figs, h.history)

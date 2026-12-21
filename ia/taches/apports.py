"""Tâche 2 — apport d'eau J+1 par barrage : LSTM, GRU et CNN 1D en concurrence, sélection sur la validation."""
from __future__ import annotations

import time
from datetime import timedelta
from pathlib import Path

import numpy as np
import pandas as pd
from sklearn.metrics import mean_absolute_error, r2_score

from .. import graphiques, modeles
from ..config import COULEURS, HYPERPARAMETRES, PART_TEST, PART_VALIDATION
from ..donnees import date_de_coupure
from . import ResultatTache


def variables_journalieres(g: pd.DataFrame, ref: float) -> tuple[np.ndarray, np.ndarray]:
    """6 variables par jour (pluie, température, neige, température en montagne, fonte de la veille, apport)
    et 3 variables météo utilisées comme 'prévision du lendemain'."""
    pluie = g["pluie_mm"].to_numpy(float)
    temp = g["temperature_c"].to_numpy(float)
    neige = g["neige_cm"].to_numpy(float)
    temp_m = g["temp_montagne_c"].fillna(g["temperature_c"]).to_numpy(float)
    fonte = np.concatenate([[0.0], np.clip(neige[:-1] - neige[1:], 0, None)])
    apport = g["apport_mm3"].to_numpy(float)
    jour = np.column_stack([pluie / 10, temp / 10, neige / 100, temp_m / 10, fonte / 10, apport / ref]).astype("float32")
    meteo = np.column_stack([pluie / 10, temp / 10, temp_m / 10]).astype("float32")
    return jour, meteo


def sequences(df_b: pd.DataFrame, refs: dict, fenetre: int):
    Xs, Xm, y, infos = [], [], [], []
    for b, g in df_b.sort_values("date_mesure").groupby("id_barrage"):
        g = g.reset_index(drop=True)
        jour, meteo = variables_journalieres(g, refs[b])
        apport = g["apport_mm3"].to_numpy(float)
        for t in range(fenetre - 1, len(g) - 1):
            Xs.append(jour[t - fenetre + 1: t + 1])
            Xm.append(meteo[t + 1])                       # en exploitation : bulletin météo du lendemain
            # APPRENTISSAGE RÉSIDUEL : la cible est la VARIATION par rapport à la veille. Le réseau part donc de
            # la prévision naïve (« demain = aujourd'hui ») et n'apprend que la correction (pluie, fonte...).
            y.append((apport[t + 1] - apport[t]) / refs[b])
            infos.append((b, g.loc[t + 1, "nom_barrage"], g.loc[t + 1, "date_mesure"], apport[t], apport[t + 1]))
    infos = pd.DataFrame(infos, columns=["id_barrage", "nom_barrage", "date_cible", "apport_veille", "apport_reel"])
    return np.array(Xs, "float32"), np.array(Xm, "float32"), np.array(y, "float32"), infos


def entrainer(df_b: pd.DataFrame, dossier: Path) -> list[ResultatTache]:
    hp = HYPERPARAMETRES["LSTM_APPORT"]
    fen = hp["fenetre_jours"]
    coupure = date_de_coupure(df_b["date_mesure"], PART_TEST)
    refs = (df_b[df_b["date_mesure"] < coupure].groupby("id_barrage")["apport_mm3"].mean().clip(lower=1e-3).to_dict())
    Xs, Xm, y, infos = sequences(df_b, refs, fen)

    app_idx = np.where((infos["date_cible"] < coupure).to_numpy())[0]
    app_idx = app_idx[np.argsort(infos.loc[app_idx, "date_cible"].to_numpy(), kind="stable")]   # ordre chronologique
    n_val = int(len(app_idx) * PART_VALIDATION)
    idx_fit, idx_val = app_idx[:-n_val], app_idx[-n_val:]
    test = (infos["date_cible"] >= coupure).to_numpy()
    refs_test = infos.loc[test, "id_barrage"].map(refs).to_numpy(float)

    candidats = {}
    for code in ("LSTM_APPORT", "GRU_APPORT", "CNN_APPORT"):
        hpc = HYPERPARAMETRES[code]
        t0 = time.time()
        m = modeles.recurrent_apport(code.split("_")[0], nb_variables=Xs.shape[2], nb_meteo=Xm.shape[1], **hpc)
        h = m.fit([Xs[idx_fit], Xm[idx_fit]], y[idx_fit], validation_data=([Xs[idx_val], Xm[idx_val]], y[idx_val]),
                  epochs=hpc["epoques_max"], batch_size=hpc["lot"], callbacks=[modeles.arret_precoce(hpc["patience"])], verbose=0)
        val_mae = float(np.mean(np.abs(m.predict([Xs[idx_val], Xm[idx_val]], verbose=0).ravel() - y[idx_val])))
        prevu = np.clip(infos.loc[test, "apport_veille"].to_numpy(float)
                        + m.predict([Xs[test], Xm[test]], verbose=0).ravel() * refs_test, 0, None)
        candidats[code] = dict(modele=m, historique=h.history, val_mae=val_mae, prevu=prevu, duree=time.time() - t0)

    gagnant = min(candidats, key=lambda c: candidats[c]["val_mae"])         # choix sur la VALIDATION, pas sur le test
    res = infos.loc[test].copy()
    reel, naif = res["apport_reel"].to_numpy(float), res["apport_veille"].to_numpy(float)
    mae_naif = float(mean_absolute_error(reel, naif))

    def detail(prevu):
        r = res.assign(p=prevu)
        return {nom: {"mae": round(float(mean_absolute_error(g.apport_reel, g.p)), 5),
                      "mae_naif": round(float(mean_absolute_error(g.apport_reel, g.apport_veille)), 5),
                      "r2": round(float(r2_score(g.apport_reel, g.p)), 4)}
                for nom, g in r.groupby("nom_barrage")}

    # Graphiques : réel vs modèle retenu (un panneau par barrage), comparaison des erreurs
    r = res.assign(p=candidats[gagnant]["prevu"])
    noms = list(r.nom_barrage.unique())
    import matplotlib.pyplot as plt
    fig, axes = plt.subplots(len(noms), 1, figsize=(11, 2.8 * len(noms)), sharex=True)
    for ax, nom in zip(np.atleast_1d(axes), noms):
        g = r[r.nom_barrage == nom]
        ax.plot(g.date_cible, g.apport_reel, color=COULEURS["serie_1"], label="Réel")
        ax.plot(g.date_cible, g.p, color=COULEURS["serie_2"], label=gagnant.split("_")[0])
        ax.set_title(f"Apport quotidien — barrage {nom}", fontsize=10)
        ax.set_ylabel("Mm³ / jour")
        ax.legend(loc="upper right", ncols=2)
    figs = [graphiques.sauver(fig, dossier, "apports_reel_vs_prevu.png")]
    maes = {f"{c.split('_')[0]}{' (retenu)' if c == gagnant else ''}": float(mean_absolute_error(reel, candidats[c]["prevu"]))
            for c in sorted(candidats, key=lambda c: c != gagnant)}
    maes["Naïve (J = J-1)"] = mae_naif
    figs.append(graphiques.comparaison_methodes(list(maes), list(maes.values()), "Erreur sur l'apport des barrages (MAE)",
                                                "Mm³ / jour (plus bas = meilleur)", dossier, "apports_comparaison.png"))

    # Prévision J+1 avec le modèle retenu (intervalle : quantiles des résidus de validation)
    mg = candidats[gagnant]["modele"]
    res_val = y[idx_val] - mg.predict([Xs[idx_val], Xm[idx_val]], verbose=0).ravel()
    q_bas, q_haut = np.quantile(res_val, [0.05, 0.95])
    previsions = []
    for b, g in df_b.sort_values("date_mesure").groupby("id_barrage"):
        g = g.reset_index(drop=True)
        jour, meteo = variables_journalieres(g, refs[b])
        p = float(mg.predict([jour[-fen:][None], meteo[-1:]], verbose=0)[0, 0])
        veille = float(g["apport_mm3"].iloc[-1])                       # cible résiduelle : on repart de la veille
        previsions.append(dict(type_prevision="APPORT_BARRAGE", id_objet=int(b),
                               date_cible=(g["date_mesure"].iloc[-1] + timedelta(days=1)).date().isoformat(),
                               valeur=round(max(0.0, veille + p * refs[b]), 4),
                               borne_basse=round(max(0.0, veille + (p + q_bas) * refs[b]), 4),
                               borne_haute=round(max(0.0, veille + (p + q_haut) * refs[b]), 4)))

    resultats = []
    for code, c in candidats.items():
        mae = float(mean_absolute_error(reel, c["prevu"]))
        chemin = str(dossier / "modeles" / f"{code.lower()}.keras")
        c["modele"].save(chemin)
        resultats.append(ResultatTache(
            code, {**HYPERPARAMETRES[code], "variables_jour": ["pluie", "temperature", "neige", "temp_montagne", "fonte_veille", "apport"],
                   "meteo_j1": ["pluie", "temperature", "temp_montagne"]},
            {"metrique_principale": "MAE (Mm³/jour)", "valeur_modele": round(mae, 5),
             "reference": "Naïve (J = J-1)", "valeur_reference": round(mae_naif, 5),
             "verdict": ("retenu — " if code == gagnant else "non retenu — ") +
                        ("meilleur que la référence naïve" if mae < mae_naif else "pas meilleur que la référence naïve"),
             "retenu": code == gagnant, "mae_validation_normalisee": round(c["val_mae"], 5),
             "r2_global": round(float(r2_score(reel, c["prevu"])), 4), "par_barrage": detail(c["prevu"]),
             "periode_test_debut": pd.Timestamp(coupure).date().isoformat()},
            round(c["duree"], 1), len(c["historique"]["loss"]), len(idx_fit), int(test.sum()), chemin,
            previsions if code == gagnant else [], [], figs if code == gagnant else [], c["historique"]))
    return resultats

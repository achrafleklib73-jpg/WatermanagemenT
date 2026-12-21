"""5.1 — Prévision de la qualité de l'eau brute au captage : turbidité, COT et ammonium à J+1, J+2, J+3.

Entrée : 14 jours x 6 stations de sonde (de l'amont vers le captage) x 4 grandeurs + pluie et saison.
La pollution et la turbidité descendent la rivière (~45 km/j) : ce qui est mesuré en amont aujourd'hui
arrive au captage dans 1 à 4 jours. Deux réseaux récurrents sont mis en concurrence (GRU, LSTM),
contre deux références : la persistance (demain = aujourd'hui) et une régression ridge sur la même fenêtre."""
from __future__ import annotations

import time

import numpy as np
import pandas as pd
from sklearn.linear_model import Ridge

from .. import graphiques as g
from ..config import HYPERPARAMETRES, POINTS_SONDES
from ..explicabilite import importance_permutation
from ..modeles import arret_precoce, fixer_graines, recurrent
from . import Normaliseur, ResultatTache, bornes_temporelles, fenetres, mae, meteo, sauver_modele, tableau_sondes, verdict

GRANDEURS_ENTREE = ["turbidite_ntu", "cot_mg_l", "ammonium_mg_l", "conductivite_us"]
CIBLES = [("turbidite_ntu", "TURBIDITE_CAPTAGE", "NTU"), ("cot_mg_l", "COT_CAPTAGE", "mg/L"), ("ammonium_mg_l", "AMMONIUM_CAPTAGE", "mg/L")]
HORIZON = 3


def preparer(donnees: dict):
    large = tableau_sondes(donnees["sondes"])
    met = meteo(donnees["sondes"]).reindex(large.index).ffill()
    colonnes = [(p, v) for p in POINTS_SONDES for v in GRANDEURS_ENTREE]
    X = large[colonnes].to_numpy(dtype="float64")
    # turbidité et ammonium : log(1+x), distributions très asymétriques (crues, rejets)
    for j, (_, v) in enumerate(colonnes):
        if v in ("turbidite_ntu", "ammonium_mg_l"):
            X[:, j] = np.log1p(X[:, j])
    X = np.column_stack([X, np.log1p(met[["pluie_mm", "pluie_3j"]].to_numpy()), met[["saison_sin", "saison_cos"]].to_numpy()])
    Yb = large[[("CAPTAGE-OER", c) for c, _, _ in CIBLES]].to_numpy(dtype="float64")
    Y = np.column_stack([np.log1p(Yb[:, 0]), Yb[:, 1], np.log1p(Yb[:, 2])])
    return large.index, X, Y, Yb


def vers_physique(Y: np.ndarray) -> np.ndarray:
    """(n, horizon, 3) en échelle transformée -> unités physiques."""
    Z = Y.copy()
    Z[..., 0] = np.expm1(Z[..., 0])
    Z[..., 2] = np.expm1(Z[..., 2])
    return Z


def executer(donnees: dict, dossier) -> list[ResultatTache]:
    hp_gru, hp_lstm = HYPERPARAMETRES["GRU_QUALITE"], HYPERPARAMETRES["LSTM_QUALITE"]
    L = hp_gru["fenetre_jours"]
    dates, X, Y, Yb = preparer(donnees)
    Xw, Yw, idx = fenetres(X, Y, L, HORIZON)           # Yw : (n, 3 jours, 3 cibles)
    d_gen = dates[idx]
    debut_val, debut_test = bornes_temporelles(pd.Series(dates))
    app, val, tst = d_gen < debut_val, (d_gen >= debut_val) & (d_gen < debut_test), d_gen >= debut_test

    # apprentissage résiduel : le réseau prévoit la VARIATION par rapport à la valeur du jour (la persistance
    # devient le point de départ, le réseau n'a plus qu'à apprendre ce que l'amont et la pluie vont changer)
    Y0 = Y[idx][:, None, :]
    D = Yw - Y0
    nx = Normaliseur().ajuster(Xw[app].reshape(-1, Xw.shape[-1]))
    ny = Normaliseur().ajuster(D[app].reshape(-1, 3))
    Xn = nx.transformer(Xw)
    Yn = ny.transformer(D).reshape(len(D), -1)
    reel = vers_physique(Yw)
    depuis_variation = lambda P: vers_physique(Y0 + ny.inverser(P.reshape(-1, HORIZON, 3)))  # noqa: E731

    # références : persistance (valeur du jour d'émission) et ridge sur la fenêtre aplatie
    persistance = np.repeat(Yb[idx][:, None, :], HORIZON, axis=1)
    ridge = Ridge(alpha=3.0).fit(Xn[app | val].reshape((app | val).sum(), -1), Yn[app | val])
    p_ridge = depuis_variation(ridge.predict(Xn.reshape(len(Xn), -1)))

    resultats, sorties, historiques = {}, {}, {}
    for code, cellule, hp in (("GRU_QUALITE", "GRU", hp_gru), ("LSTM_QUALITE", "LSTM", hp_lstm)):
        fixer_graines()
        t0 = time.time()
        modele = recurrent(cellule, L, X.shape[1], HORIZON * 3, hp)
        h = modele.fit(Xn[app], Yn[app], validation_data=(Xn[val], Yn[val]), epochs=hp["epoques_max"], batch_size=hp["lot"],
                       callbacks=arret_precoce(hp["patience"]), verbose=0, shuffle=True)
        duree = time.time() - t0
        prev = depuis_variation(modele.predict(Xn, verbose=0))
        sorties[code] = (modele, prev, h, duree)
        historiques[cellule] = h.history

    # métriques sur le test
    def erreurs(prev):
        return {type_: [mae(reel[tst, k, j], prev[tst, k, j]) for k in range(HORIZON)] for j, (_, type_, _) in enumerate(CIBLES)}

    moyennes = {type_: float(np.mean(np.abs(reel[tst, :, j]))) for j, (_, type_, _) in enumerate(CIBLES)}

    def erreur_normalisee(err):
        return float(np.mean([v / moyennes[t] for t, vals in err.items() for v in vals]))

    err_ref = {"Persistance": erreurs(persistance), "Ridge": erreurs(p_ridge)}
    err_mod = {code: erreurs(sorties[code][1]) for code in sorties}
    # choix du modèle de production sur la VALIDATION (le test reste aveugle)
    score_val = {code: float(np.mean([mae(reel[val, :, j], sorties[code][1][val, :, j]) / np.mean(np.abs(reel[val, :, j]))
                                      for j in range(3)])) for code in sorties}
    gagnant = min(score_val, key=score_val.get)

    for code, (modele, prev, h, duree) in sorties.items():
        cellule = code.split("_")[0]
        hp = hp_gru if cellule == "GRU" else hp_lstm
        e = err_mod[code]
        # intervalle 90 % : quantiles des résidus de validation, par cible et par horizon
        res_val = reel[val] - prev[val]
        q05, q95 = np.quantile(res_val, 0.05, axis=0), np.quantile(res_val, 0.95, axis=0)
        couverture = float(np.mean((reel[tst] >= prev[tst] + q05) & (reel[tst] <= prev[tst] + q95)))
        nm, npers = erreur_normalisee(e), erreur_normalisee(err_ref["Persistance"])
        m = dict(
            metrique_principale="Erreur normalisée moyenne (3 paramètres x J+1..J+3, MAE / moyenne)",
            valeur_modele=round(nm, 4), reference="Persistance", valeur_reference=round(npers, 4),
            verdict=verdict(nm, npers, nom_ref="la persistance"),
            erreur_normalisee_ridge=round(erreur_normalisee(err_ref["Ridge"]), 4),
            note=("La turbidité au captage dépend surtout de la pluie des jours suivants : sans prévision météorologique en entrée, "
                  "aucune méthode ne bat nettement la persistance à J+1 sur ce paramètre. Le gain vient de l'ammonium et du COT, "
                  "qui arrivent de l'amont avec un délai de 1 à 4 jours."),
            mae_par_horizon={t: [round(v, 4) for v in e[t]] for t in e},
            mae_persistance={t: [round(v, 4) for v in err_ref["Persistance"][t]] for t in e},
            mae_ridge={t: [round(v, 4) for v in err_ref["Ridge"][t]] for t in e},
            gain_vs_persistance_pct={t: round(100 * (1 - np.mean(e[t]) / np.mean(err_ref["Persistance"][t])), 1) for t in e},
            couverture_intervalle_90=round(couverture, 3),
            score_validation=round(score_val[code], 4),
            choisi_en_production=code == gagnant,
            mae_reference={t: round(e[t][0], 4) for t in e},     # utilisé par ia.sp_SurveillerDerive
        )
        r = ResultatTache(code, hp, m, duree_s=round(duree, 1), nb_epoques=len(h.history["loss"]),
                          nb_app=int(app.sum()), nb_test=int(tst.sum()), en_production=code == gagnant, historique=h.history)
        if code == gagnant:
            for i in np.where(tst)[0]:
                d0 = d_gen[i]
                for k in range(HORIZON):
                    for j, (_, type_, _) in enumerate(CIBLES):
                        v = max(float(prev[i, k, j]), 0.0)
                        r.previsions.append(dict(type_prevision=type_, point="CAPTAGE-OER", date_generation=d0.date().isoformat(),
                                                 date_cible=(d0 + pd.Timedelta(days=k + 1)).date().isoformat(), horizon_j=k + 1,
                                                 valeur=round(v, 4), borne_basse=round(max(v + q05[k, j], 0.0), 4),
                                                 borne_haute=round(v + q95[k, j], 4)))
            r.fichier_modele = sauver_modele(modele, dossier, code)
        resultats[code] = r

    # graphiques
    gr = resultats[gagnant]
    p = sorties[gagnant][1]
    dt = d_gen[tst] + pd.Timedelta(days=1)
    gr.graphiques.append(g.reel_vs_prevu(dt, reel[tst, 0, 0], {f"{gagnant.split('_')[0]} J+1": p[tst, 0, 0], "Persistance": persistance[tst, 0, 0]},
                                         "Turbidité de l'eau brute au captage : prévision à J+1 (période de test)", "NTU",
                                         dossier, "qualite_turbidite_j1.png"))
    gr.graphiques.append(g.erreurs_par_horizon(
        {"GRU": err_mod["GRU_QUALITE"]["TURBIDITE_CAPTAGE"], "LSTM": err_mod["LSTM_QUALITE"]["TURBIDITE_CAPTAGE"],
         "Ridge": err_ref["Ridge"]["TURBIDITE_CAPTAGE"], "Persistance": err_ref["Persistance"]["TURBIDITE_CAPTAGE"]},
        "Erreur de prévision de la turbidité selon l'horizon", "MAE (NTU)", dossier, "qualite_horizons.png"))
    gr.graphiques.append(g.comparaison_methodes(
        [gagnant.split("_")[0], "LSTM" if gagnant.startswith("GRU") else "GRU", "Ridge", "Persistance"],
        [np.mean(err_mod[gagnant]["AMMONIUM_CAPTAGE"]), np.mean(err_mod["LSTM_QUALITE" if gagnant.startswith("GRU") else "GRU_QUALITE"]["AMMONIUM_CAPTAGE"]),
         np.mean(err_ref["Ridge"]["AMMONIUM_CAPTAGE"]), np.mean(err_ref["Persistance"]["AMMONIUM_CAPTAGE"])],
        "Ammonium au captage : erreur moyenne J+1..J+3", "MAE (mg/L)", dossier, "qualite_ammonium.png"))
    # explicabilité : quelle station amont le réseau utilise-t-il pour prévoir le captage ?
    modele_g = sorties[gagnant][0]
    forme = Xn.shape[1:]
    plat = Xn[tst].reshape(int(tst.sum()), -1)
    nf = X.shape[1]
    groupes = {p: [t * nf + k * len(GRANDEURS_ENTREE) + j for t in range(L) for j in range(len(GRANDEURS_ENTREE))]
               for k, p in enumerate(POINTS_SONDES)}
    groupes["Pluie"] = [t * nf + len(POINTS_SONDES) * len(GRANDEURS_ENTREE) + j for t in range(L) for j in range(2)]
    imp = importance_permutation(lambda Z: modele_g.predict(Z.reshape(-1, *forme), verbose=0), plat, Yn[tst],
                                 lambda a, b: float(np.mean(np.abs(a - b))), groupes)
    gr.metriques["importance_stations"] = imp
    gr.graphiques.append(g.importance(imp, "Ce que regarde le réseau pour prévoir le captage", "hausse de l'erreur (normalisée)",
                                      dossier, "qualite_importance.png"))
    for r in resultats.values():
        r.metriques["mae_ridge_moyenne"] = {t: round(float(np.mean(v)), 4) for t, v in err_ref["Ridge"].items()}
    return [resultats["GRU_QUALITE"], resultats["LSTM_QUALITE"]]

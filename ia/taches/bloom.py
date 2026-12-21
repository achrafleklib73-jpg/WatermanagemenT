"""5.1 — Prévision des efflorescences algales (eutrophisation) dans la retenue : chlorophylle a à J+1..J+7.

Le développement du phytoplancton suit, avec 1 à 2 semaines de retard, la chaleur de l'eau, l'ensoleillement et
le stock de nutriments apporté par les pluies : une fenêtre de 21 jours permet de l'anticiper. Une alerte à J+7
laisse le temps de préparer le charbon actif et d'abaisser la cote de prise d'eau."""
from __future__ import annotations

import time

import numpy as np
import pandas as pd
from sklearn.linear_model import Ridge

from .. import graphiques as g
from ..config import HYPERPARAMETRES
from ..modeles import arret_precoce, fixer_graines, recurrent
from . import Normaliseur, ResultatTache, bornes_temporelles, fenetres, mae, meteo, sauver_modele, tableau_sondes, verdict

POINT = "RET-SURFACE"


def executer(donnees: dict, dossier, contexte: dict) -> ResultatTache:
    hp = HYPERPARAMETRES["GRU_BLOOM"]
    L, H = hp["fenetre_jours"], hp["horizon_j"]
    seuil_bloom = float(donnees["reference"].set_index("code").at["SEUIL_CHLOROPHYLLE_BLOOM", "valeur"])
    large = tableau_sondes(donnees["sondes"], points=[POINT])
    met = meteo(donnees["sondes"]).reindex(large.index).ffill()
    chla = large[(POINT, "chlorophylle_ug_l")].to_numpy(dtype="float64")
    X = np.column_stack([
        np.log1p(chla), np.log1p(large[(POINT, "phycocyanine_ug_l")].to_numpy()), large[(POINT, "temperature_c")].to_numpy(),
        large[(POINT, "nitrates_mg_l")].to_numpy(), large[(POINT, "oxygene_mg_l")].to_numpy(), large[(POINT, "ph")].to_numpy(),
        met["temperature_air_c"].to_numpy(), met["ensoleillement_h"].to_numpy(), np.log1p(met["api_lent"].to_numpy()),
        met["pluie_mm"].rolling(120, min_periods=1).sum().to_numpy() / 100, met["saison_sin"].to_numpy(), met["saison_cos"].to_numpy()])
    Y = np.log1p(chla)[:, None]
    Xw, Yw, idx = fenetres(X, Y, L, H)
    Yw = Yw[..., 0]
    d_gen = large.index[idx]
    debut_val, debut_test = bornes_temporelles(pd.Series(large.index))
    app, val, tst = d_gen < debut_val, (d_gen >= debut_val) & (d_gen < debut_test), d_gen >= debut_test

    Y0 = Y[idx]                                  # apprentissage résiduel : variation par rapport au jour d'émission
    D = Yw - Y0
    nx, ny = Normaliseur().ajuster(Xw[app].reshape(-1, X.shape[1])), Normaliseur().ajuster(D[app].reshape(-1, 1))
    Xn, Yn = nx.transformer(Xw), ny.transformer(D[..., None])[..., 0]
    reel = np.expm1(Yw)
    depuis_variation = lambda P: np.expm1(Y0 + ny.inverser(P[..., None])[..., 0]).clip(0)  # noqa: E731

    fixer_graines()
    t0 = time.time()
    modele = recurrent("GRU", L, X.shape[1], H, hp)
    h = modele.fit(Xn[app], Yn[app], validation_data=(Xn[val], Yn[val]), epochs=hp["epoques_max"], batch_size=hp["lot"],
                   callbacks=arret_precoce(hp["patience"]), verbose=0)
    duree = time.time() - t0
    prev = depuis_variation(modele.predict(Xn, verbose=0))
    persistance = np.repeat(chla[idx][:, None], H, axis=1)
    ridge = Ridge(alpha=3.0).fit(Xn[app | val].reshape((app | val).sum(), -1), Yn[app | val])
    p_ridge = depuis_variation(ridge.predict(Xn.reshape(len(Xn), -1)))

    err = lambda p: [mae(reel[tst, k], p[tst, k]) for k in range(H)]  # noqa: E731
    e_mod, e_pers, e_ridge = err(prev), err(persistance), err(p_ridge)

    def alerte(p):           # alerte anticipée : efflorescence prévue à J+7
        vrai, pred = reel[:, H - 1] > seuil_bloom, p[:, H - 1] > seuil_bloom
        sel = tst | val       # les efflorescences sont estivales : validation + test pour avoir des cas positifs
        vp = int((vrai & pred & sel).sum())
        return dict(efflorescences=int((vrai & sel).sum()), anticipees=vp, fausses_alertes=int((~vrai & pred & sel).sum()),
                    rappel=round(vp / max(int((vrai & sel).sum()), 1), 3))

    res_val = reel[val] - prev[val]
    q05, q95 = np.quantile(res_val, 0.05, axis=0), np.quantile(res_val, 0.95, axis=0)
    m = dict(
        metrique_principale="MAE chlorophylle a J+7 (µg/L)",
        valeur_modele=round(e_mod[-1], 3), reference="Persistance", valeur_reference=round(e_pers[-1], 3),
        verdict=verdict(e_mod[-1], e_pers[-1], nom_ref="la persistance"),
        mae_par_horizon=[round(v, 3) for v in e_mod], mae_persistance=[round(v, 3) for v in e_pers], mae_ridge=[round(v, 3) for v in e_ridge],
        alerte_j7_ia=alerte(prev), alerte_j7_persistance=alerte(persistance), seuil_bloom_ug_l=seuil_bloom,
        mae_reference={"CHLOROPHYLLE_RETENUE": round(e_mod[-1], 4)},
    )
    r = ResultatTache("GRU_BLOOM", hp, m, duree_s=round(duree, 1), nb_epoques=len(h.history["loss"]), nb_app=int(app.sum()),
                      nb_test=int(tst.sum()), historique=h.history)
    r.fichier_modele = sauver_modele(modele, dossier, "GRU_BLOOM")
    for i in np.where(tst)[0]:
        for k in range(H):
            v = float(prev[i, k])
            r.previsions.append(dict(type_prevision="CHLOROPHYLLE_RETENUE", point=POINT, date_generation=d_gen[i].date().isoformat(),
                                     date_cible=(d_gen[i] + pd.Timedelta(days=k + 1)).date().isoformat(), horizon_j=k + 1,
                                     valeur=round(v, 3), borne_basse=round(max(v + q05[k], 0), 3), borne_haute=round(v + q95[k], 3)))
    vue = val | tst
    r.graphiques.append(g.reel_vs_prevu(d_gen[vue] + pd.Timedelta(days=H), reel[vue, H - 1],
                                        {"GRU (prévu 7 jours avant)": prev[vue, H - 1], "Persistance": persistance[vue, H - 1]},
                                        "Chlorophylle a dans la retenue : prévision à 7 jours (validation + test)", "µg/L",
                                        dossier, "bloom_j7.png", seuil=seuil_bloom))
    r.graphiques.append(g.erreurs_par_horizon({"GRU": e_mod, "Ridge": e_ridge, "Persistance": e_pers},
                                              "Chlorophylle a : erreur selon l'horizon (test)", "MAE (µg/L)", dossier, "bloom_horizons.png"))
    return r

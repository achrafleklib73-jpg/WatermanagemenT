"""Tests unitaires de la partie IA (sans base de données).
Lancement : py -3.11 -m unittest discover -s ia\\tests -t ."""
import json
import unittest

import numpy as np
import pandas as pd

from ia.donnees import date_de_coupure
from ia.registre import _json
from ia.taches import consommation, fuites, qualite
from ia.taches.apports import variables_journalieres


class TestConsommation(unittest.TestCase):
    def setUp(self):
        n = 20
        self.df = pd.DataFrame({
            "besoin_ref_m3_jour": [1000.0] * n, "jour_semaine": np.arange(n) % 7, "mois": [1] * n,
            "temp_moy": np.linspace(10, 30, n), "pluie_moy": [0.0] * n, "est_ferie": [0] * n, "est_ramadan": [0] * n,
            "conso_j1": [900.0] * n, "conso_j7": [950.0] * n, "conso_moy7": [920.0] * n,
            "type_zone": ["Urbaine"] * 10 + ["Agricole"] * 10})

    def test_mape(self):
        self.assertAlmostEqual(consommation.mape([100, 200], [110, 180]), 10.0)

    def test_caracteristiques_normalisees(self):
        X = consommation.caracteristiques(self.df)
        self.assertEqual(len(X), 20)
        self.assertTrue(((X["jour_sin"] >= -1) & (X["jour_sin"] <= 1)).all())
        self.assertAlmostEqual(X["conso_j1"].iloc[0], 0.9)                  # volume / besoin de référence
        self.assertTrue((X[[c for c in X if c.startswith("type_")]].sum(axis=1) == 1).all())   # one-hot


class TestDecoupage(unittest.TestCase):
    def test_coupure_chronologique(self):
        dates = pd.Series(pd.date_range("2025-01-01", periods=100))
        c = date_de_coupure(dates, 0.2)
        self.assertEqual((dates < c).sum(), 80)


class TestApports(unittest.TestCase):
    def test_fonte_jamais_negative(self):
        g = pd.DataFrame({"pluie_mm": [0, 5, 0, 0], "temperature_c": [5, 3, 8, 10], "neige_cm": [10, 20, 15, 5],
                          "temp_montagne_c": [None, -2, 1, 3], "apport_mm3": [1, 1, 2, 3]})
        jour, meteo = variables_journalieres(g, ref=1.0)
        self.assertEqual(jour.shape, (4, 6))
        self.assertEqual(meteo.shape, (4, 3))
        self.assertTrue((jour[:, 4] >= 0).all())
        self.assertAlmostEqual(float(jour[2, 4]), 0.5)                      # 20 -> 15 cm = 5 cm de fonte / 10


class TestApportsResiduel(unittest.TestCase):
    def test_cible_est_la_variation_depuis_la_veille(self):
        from ia.taches.apports import sequences
        n = 20
        g = pd.DataFrame({"id_barrage": [1] * n, "nom_barrage": ["B"] * n, "date_mesure": pd.date_range("2026-01-01", periods=n),
                          "pluie_mm": [0.0] * n, "temperature_c": [10.0] * n, "neige_cm": [0.0] * n, "temp_montagne_c": [0.0] * n,
                          "apport_mm3": np.arange(n, dtype=float)})          # apport = 0, 1, 2, ... : variation constante de 1
        Xs, Xm, y, infos = sequences(g, {1: 2.0}, 14)
        self.assertEqual(Xs.shape, (n - 14, 14, 6))
        self.assertTrue(np.allclose(y, 0.5))                               # (a[t+1] - a[t]) / référence = 1 / 2
        self.assertTrue(np.allclose(infos["apport_reel"] - infos["apport_veille"], 1.0))


class TestFuites(unittest.TestCase):
    def setUp(self):
        n = 12
        self.df = pd.DataFrame({
            "id_secteur": [1] * n, "code": ["S1"] * n, "date_mesure": pd.date_range("2026-01-01", periods=n),
            "debit_nocturne_min_m3h": [100.0] * 6 + [140.0] * 4 + [100.0] * 2, "mnf_ref_m3h": [100.0] * n,
            "volume_facture_m3": [800.0] * n, "volume_injecte_m3": [1000.0] * n,
            "pression_moy_bar": [3.0] * n, "pression_ref_bar": [3.0] * n,
            "fuite_reelle": [0] * 6 + [1] * 4 + [0] * 2})

    def test_preparer_ratios(self):
        d = fuites.preparer(self.df)
        self.assertAlmostEqual(d["ratio_debit_nuit"].iloc[7], 1.4)
        self.assertAlmostEqual(d["rendement"].iloc[0], 0.8)

    def test_score_ne_compte_que_le_sens_fuite(self):
        # débit de nuit +2σ (sens fuite), rendement +3σ (sens INVERSE : ignoré), pression -1σ (sens fuite)
        s = fuites.score_fuite(np.array([[2.0, 3.0, -1.0], [-2.0, 3.0, 1.0]]))
        self.assertEqual(s.tolist(), [5.0, 0.0])

    def test_evenements_et_delai(self):
        meta = self.df[["id_secteur", "date_mesure"]].assign(fuite=self.df["fuite_reelle"])
        alerte = np.zeros(12, bool)
        alerte[8] = True                                                  # 3e jour de la fuite (jours 6 à 9)
        total, detectes, delais = fuites.evenements(meta, alerte)
        self.assertEqual((total, detectes, delais), (1, 1, [2]))


class TestQualite(unittest.TestCase):
    def test_seuil_f2_privilegie_le_rappel(self):
        rng = np.random.default_rng(0)
        y = np.array([0] * 900 + [1] * 30)
        p = np.clip(np.where(y == 1, 0.65, 0.25) + rng.normal(0, 0.12, 930), 0, 1)
        s2, s05 = qualite.seuil_f_beta(y, p, 2.0), qualite.seuil_f_beta(y, p, 0.5)
        self.assertLess(s2, s05)                                          # F2 -> seuil plus bas -> plus de détections
        self.assertGreaterEqual(((p >= s2) & (y == 1)).sum() / 30, ((p >= s05) & (y == 1)).sum() / 30)

    def test_regle_metier(self):
        df = pd.DataFrame({"chlore_mgl": [0.1, 0.5, 0.5], "turbidite_ntu": [1, 6, 1]})
        self.assertEqual(qualite.regle_metier(df).tolist(), [1, 1, 0])


class TestArchitecturesApports(unittest.TestCase):
    def test_trois_candidats_meme_interface(self):
        from ia.modeles import recurrent_apport
        x = np.zeros((2, 14, 6), "float32"), np.zeros((2, 3), "float32")
        for t in ("LSTM", "GRU", "CNN"):
            m = recurrent_apport(t, fenetre_jours=14, nb_variables=6, nb_meteo=3, unites=8, dense=4, taux_apprentissage=1e-3)
            self.assertEqual(m.predict(list(x), verbose=0).shape, (2, 1), t)


class TestTransformerQuantiles(unittest.TestCase):
    def test_quantiles_toujours_ordonnes(self):
        from ia.modeles import QuantilesMonotones
        brut = np.random.default_rng(0).normal(0, 3, (5, 7, 3)).astype("float32")
        q = np.asarray(QuantilesMonotones()(brut))
        self.assertTrue((q[..., 0] <= q[..., 1]).all() and (q[..., 1] <= q[..., 2]).all())

    def test_perte_pinball_asymetrique(self):
        from ia.modeles import perte_pinball
        y = np.zeros((1, 1), "float32")
        sous = float(perte_pinball(y, np.full((1, 1, 3), -1.0, "float32")))   # prévision trop basse
        sur = float(perte_pinball(y, np.full((1, 1, 3), 1.0, "float32")))     # prévision trop haute
        self.assertAlmostEqual(sous, (0.1 + 0.5 + 0.9) / 3, places=5)
        self.assertAlmostEqual(sur, (0.9 + 0.5 + 0.1) / 3, places=5)

    def test_calendrier_connu_a_l_avance(self):
        from ia.taches.horizon import calendrier_jour
        cal = pd.DataFrame({"est_ferie": [1, 0], "est_ramadan": [0, 1]}, index=pd.to_datetime(["2026-11-18", "2026-11-21"]))
        c = calendrier_jour(pd.Series(pd.to_datetime(["2026-11-18", "2026-11-21"])), cal)
        self.assertEqual(c.shape, (2, 5))
        self.assertEqual(c[0, 3], 1.0)                                       # 18/11 : férié
        self.assertEqual(c[1, 2], 1.0)                                       # 21/11/2026 : samedi -> week-end


class TestCompteurs(unittest.TestCase):
    def test_interpretation_de_la_forme(self):
        from ia.taches.compteurs import interpreter
        base = np.ones((4, 24))
        base[0, -6:] = 0.03      # compteur bloqué
        base[1, -6:] = 0.35      # fraude
        base[2, -6:] = 2.0       # fuite après compteur
        self.assertEqual(interpreter(base).tolist(), ["COMPTEUR_BLOQUE", "FRAUDE", "FUITE_APRES_COMPTEUR", "ATYPIQUE"])

    def test_regle_annuelle_aveugle_aux_anomalies_anciennes(self):
        from ia.taches.compteurs import regle_annuelle
        recente, ancienne = np.ones(24), np.ones(24)
        recente[-5:] = 0.05                      # depuis 5 mois : la règle la voit
        ancienne[-18:] = 0.05                    # depuis 18 mois : les deux périodes comparées sont touchées
        self.assertEqual(regle_annuelle(np.vstack([recente, ancienne])).tolist(), [True, False])


class TestExplicabilite(unittest.TestCase):
    def test_variable_inutile_importance_nulle(self):
        from ia.explicabilite import importance_permutation
        rng = np.random.default_rng(1)
        X = rng.normal(size=(500, 2))
        y = 3 * X[:, 0]                                                     # seule la 1re colonne compte
        imp = importance_permutation(lambda x: 3 * x[:, 0], X, y, lambda a, b: float(np.mean((a - b) ** 2)),
                                     {"utile": [0], "inutile": [1]})
        self.assertGreater(imp["utile"], 1.0)
        self.assertEqual(imp["inutile"], 0.0)

    def test_groupes_par_prefixe(self):
        from ia.explicabilite import groupes_par_prefixe
        g = groupes_par_prefixe(["jour_sin", "jour_cos", "pluie", "type_A"], {"jour": ("jour_",), "type": ("type_",)})
        self.assertEqual(g, {"jour": [0, 1], "type": [3], "pluie": [2]})


class TestRegistre(unittest.TestCase):
    def test_json_types_numpy(self):
        s = _json({"a": np.float32(1.5), "b": np.int64(3), "c": np.bool_(True), "d": pd.Timestamp("2026-01-01")})
        self.assertEqual(json.loads(s)["b"], 3)
        self.assertTrue(json.loads(s)["c"])


if __name__ == "__main__":
    unittest.main()

"""Tests unitaires de la partie IA (sans SQL Server) : py -3.11 -m unittest discover -s ia/tests -t ."""
import json
import unittest

import numpy as np
import pandas as pd

from ia import registre
from ia.config import OBJECTIFS
from ia.taches import Normaliseur, bornes_temporelles, compte_evenements, dedoublonner, fenetres, verdict
from ia.taches.pollution import filtre_bassin
from ia.taches.procede import cout_doses, dose_regle, jumeau, violations
from ia.taches.tracage import attenuation, cosinus, entrees, masque_amont


class TestDecoupage(unittest.TestCase):
    def test_bornes_chronologiques(self):
        dates = pd.Series(pd.date_range("2025-01-01", periods=100))
        debut_val, debut_test = bornes_temporelles(dates, part_test=0.2, part_val=0.1)
        self.assertEqual(debut_test, pd.Timestamp("2025-03-22"))      # 80e jour
        self.assertLess(debut_val, debut_test)

    def test_fenetres_sans_fuite_du_futur(self):
        X = np.arange(20, dtype=float)[:, None]
        Xw, Yw, idx = fenetres(X, X, longueur=5, horizon_max=3)
        self.assertEqual(Xw.shape, (13, 5, 1))
        for k, t in enumerate(idx):
            self.assertEqual(Xw[k, -1, 0], t)                 # dernière entrée = jour d'émission
            self.assertEqual(Yw[k, 0, 0], t + 1)              # première cible = lendemain
            self.assertTrue((Xw[k] <= t).all())

    def test_normaliseur_inverse(self):
        X = np.random.default_rng(0).normal(5, 3, (200, 4))
        n = Normaliseur().ajuster(X)
        np.testing.assert_allclose(n.inverser(n.transformer(X)), X, rtol=1e-5)


class TestEvaluation(unittest.TestCase):
    def setUp(self):
        self.fen = pd.DataFrame({"id_evenement": [1, 1, 2], "point": ["A", "B", "A"],
                                 "debut_passage": pd.to_datetime(["2025-01-10", "2025-01-11", "2025-02-01"]),
                                 "fin_passage": pd.to_datetime(["2025-01-11", "2025-01-12", "2025-02-02"])})

    def test_episodes_et_fausses_alertes(self):
        det = pd.DataFrame({"point": ["A", "B", "A"], "date": pd.to_datetime(["2025-01-10", "2025-01-12", "2025-03-01"])})
        e = compte_evenements(det, self.fen)
        self.assertEqual(e["episodes"], 2)
        self.assertEqual(e["episodes_detectes"], 1)
        self.assertEqual(e["fausses_alertes"], 1)
        self.assertAlmostEqual(e["precision"], 2 / 3)

    def test_dedoublonnage_trois_jours(self):
        det = pd.DataFrame({"point": ["A"] * 4, "date": pd.to_datetime(["2025-01-01", "2025-01-02", "2025-01-04", "2025-01-05"])})
        self.assertEqual(len(dedoublonner(det)), 2)          # 01 gardé, 02 et 04 absorbés, 05 nouveau

    def test_verdict_honnete(self):
        self.assertIn("Meilleur", verdict(0.8, 1.0))
        self.assertIn("Moins bon", verdict(1.3, 1.0))
        self.assertIn("Meilleur", verdict(0.9, 0.7, plus_petit_meilleur=False))


class TestJumeau(unittest.TestCase):
    """La réplique Python doit suivre la physique de traitement.fn_ModeleProcede."""

    def eau(self, **k):
        base = dict(turb=20.0, cot=4.0, nh4=0.1, temp=18.0, pest=0.05, no3=10.0, coag=20.0, cap=0.0, cl=2.0)
        base.update(k)
        return jumeau(**base)

    def test_coagulant_abaisse_la_turbidite(self):
        self.assertGreater(self.eau(coag=5)["turbidite"], self.eau(coag=25)["turbidite"])

    def test_surdosage_augmente_l_aluminium(self):
        self.assertGreater(self.eau(coag=60)["aluminium"], self.eau(coag=20)["aluminium"])

    def test_chlore_et_thm(self):
        faible, fort = self.eau(cl=1.0), self.eau(cl=3.0)
        self.assertGreater(fort["chlore"], faible["chlore"])
        self.assertGreater(fort["thm"], faible["thm"])

    def test_ammonium_consomme_le_chlore(self):
        self.assertLess(self.eau(nh4=0.6)["chlore"], self.eau(nh4=0.05)["chlore"])

    def test_charbon_actif_abat_les_pesticides(self):
        self.assertLess(self.eau(pest=0.5, cap=20)["pesticides"], self.eau(pest=0.5, cap=0)["pesticides"])

    def test_cout_coherent_avec_le_jumeau(self):
        q = self.eau(coag=18, cap=10, cl=2.2)
        self.assertAlmostEqual(float(q["cout"]), float(cout_doses(18, 10, 2.2, 20.0)), places=9)

    def test_violations(self):
        q = {k: np.array([v]) for k, v in dict(turbidite=0.2, chlore=0.5, thm=40, aluminium=60, nitrates=10, pesticides=0.01).items()}
        self.assertEqual(int(violations(q)[0]), 0)
        q["chlore"] = np.array([0.1])
        q["thm"] = np.array([OBJECTIFS["thm_max"] + 1])
        self.assertEqual(int(violations(q)[0]), 2)

    def test_regle_de_dosage(self):
        e = pd.DataFrame({"turbidite_brute": [50.0], "cot_brut": [5.0], "pesticides_brut_ug_l": [0.4], "phycocyanine_brute": [1.0],
                          "temperature_c": [25.0], "ammonium_brut": [0.5]})
        r = dose_regle(e).iloc[0]
        self.assertAlmostEqual(r["coag"], 9 + 9 + 5)
        self.assertEqual(r["cap"], 15)
        self.assertAlmostEqual(r["cl"], 3.8)


class TestTracage(unittest.TestCase):
    def setUp(self):
        self.sources = pd.DataFrame({"source": ["S1", "S2"], "pk_source": [30.0, 80.0]})
        self.A = np.array([[0, 4.0, 8, 6, 0, -2.5, 0], [1500, 2.0, 10, 8, 0, -2, 0.5]])
        self.echelle = np.abs(self.A).max(axis=0)
        self.echelle[self.echelle == 0] = 1

    def test_seules_les_sources_amont(self):
        m = masque_amont(np.array([50.0, 100.0]), self.sources)
        np.testing.assert_array_equal(m, [[1, 0], [1, 1]])

    def test_cosinus_retrouve_la_signature(self):
        sim = cosinus(self.A[1:2] * 0.3, np.array([100.0]), self.sources, self.A, self.echelle)
        self.assertEqual(int(np.argmax(sim)), 1)

    def test_attenuation(self):
        p = pd.Series({"LONGUEUR_ATTENUATION_KM": 140.0, "FACTEUR_DILUTION_RETENUE": 0.35})
        self.assertAlmostEqual(float(attenuation(0, False, p)), 1.0)
        self.assertAlmostEqual(float(attenuation(140, True, p)), np.exp(-1) * 0.35)

    def test_entrees_normalisees(self):
        X = entrees(self.A, np.array([100.0, 100.0]), self.echelle)
        np.testing.assert_allclose(np.linalg.norm(X[:, :7], axis=1), 1, rtol=1e-5)


class TestEpisodeBassin(unittest.TestCase):
    def setUp(self):
        jours = pd.to_datetime(["2026-12-19", "2026-12-20"])
        self.s = pd.DataFrame([dict(point=p, pk_km=k, date_mesure=j, pluie_3j_brut=pl)
                               for j, pl in zip(jours, [0.0, 34.5]) for p, k in (("AMONT", 0), ("VILLE", 20), ("INDUS", 35))])

    def test_crue_ecarte_les_points_comparables_a_la_reference(self):
        cand = pd.DataFrame(dict(point=["AMONT", "VILLE", "INDUS"], date=pd.Timestamp("2026-12-20"), score=[1.4, 1.5, 3.0]))
        garde = filtre_bassin(cand, self.s, 1.5)
        self.assertEqual(garde["point"].tolist(), ["INDUS"])          # référence écartée (pluie), VILLE < 1,5 x 1,4

    def test_sans_anomalie_de_reference_rien_ne_change(self):
        cand = pd.DataFrame(dict(point=["VILLE", "INDUS"], date=pd.Timestamp("2026-12-19"), score=[1.1, 1.2]))
        self.assertEqual(len(filtre_bassin(cand, self.s, 1.5)), 2)


class TestRegistre(unittest.TestCase):
    def test_json_sans_nan(self):
        texte = registre._json(registre._propre({"a": float("nan"), "b": {"c": float("inf")}, "d": np.float32(1.5)}))
        self.assertEqual(json.loads(texte), {"a": None, "b": {"c": None}, "d": 1.5})


if __name__ == "__main__":
    unittest.main()

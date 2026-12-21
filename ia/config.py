"""Paramètres centralisés : reproductibilité, découpages, hyperparamètres, charte graphique."""
import os
from pathlib import Path

os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "2")      # TensorFlow silencieux
os.environ.setdefault("TF_ENABLE_ONEDNN_OPTS", "0")     # résultats numériquement reproductibles

RACINE = Path(__file__).resolve().parent
DOSSIER_RESULTATS = RACINE / "resultats"
DOSSIER_DEMO = RACINE / "donnees_demo"
BASE_PAR_DEFAUT = "QualiteEau"

GRAINE = 42
PART_TEST = 0.15                 # les 15 % les plus récents (~110 jours) servent au test (séries temporelles)
PART_VALIDATION = 0.15           # fin de la période d'apprentissage : arrêt précoce, seuils, choix de modèle

# Points équipés de sondes, de l'amont vers l'aval
POINTS_SONDES = ["OER-AMONT", "OER-AVAL-VILLE", "OER-AVAL-INDUS", "OER-AVAL-AGRI", "RET-SURFACE", "CAPTAGE-OER"]
GRANDEURS_SONDE = ["conductivite_us", "ammonium_mg_l", "turbidite_ntu", "cot_mg_l", "nitrates_mg_l", "oxygene_mg_l", "ph"]
CODES_GRANDEURS = ["COND", "NH4", "TURB", "COT", "NO3", "O2", "PH"]

HYPERPARAMETRES = {
    "GRU_QUALITE":   dict(fenetre_jours=14, unites=32, dense=32, dropout=0.1, taux_apprentissage=2e-3, lot=32, epoques_max=250, patience=25),
    "LSTM_QUALITE":  dict(fenetre_jours=14, unites=32, dense=32, dropout=0.1, taux_apprentissage=2e-3, lot=32, epoques_max=250, patience=25),
    "NBM_POLLUTION": dict(couches=[48, 24], taux_apprentissage=1e-3, lot=64, epoques_max=300, patience=25,
                          part_ecartee_pct=8, centile_seuil=99.0,
                          facteur_episode_bassin=1.5),   # = ref.Parametre FACTEUR_EPISODE_BASSIN
    "MLP_TRACAGE":   dict(couches=[64, 32], dropout=0.2, taux_apprentissage=1e-3, lot=128, epoques_max=120, patience=12,
                          nb_exemples_synthetiques=14000),
    "GRU_BLOOM":     dict(fenetre_jours=21, horizon_j=7, unites=24, dense=16, dropout=0.1, taux_apprentissage=2e-3, lot=32,
                          epoques_max=300, patience=30),
    "MLP_ECOLI":     dict(couches=[32, 16], dropout=0.2, taux_apprentissage=1e-3, lot=32, epoques_max=400, patience=40,
                          beta=2, part_test=0.25, seuil_ecoli=2000),
    "MLP_PROCEDE":   dict(couches=[64, 64], taux_apprentissage=1e-3, lot=32, epoques_max=600, patience=40),
    "AE_MAINTENANCE": dict(fenetre_jours=7, couches=[16, 6], taux_apprentissage=2e-3, lot=64, epoques_max=250, patience=20,
                           centile_seuil=99.5, jours_alerte_max=25),
}

# Objectifs de production (identiques à ref.Parametre) et marges de sécurité de l'optimiseur
OBJECTIFS = dict(turbidite_max=0.5, chlore_min=0.3, chlore_max=1.0, thm_max=80, aluminium_max=150, nitrates_max=45, pesticides_max=0.3)
MARGES = dict(turbidite_max=0.40, chlore_min=0.38, chlore_max=0.85, thm_max=70, aluminium_max=120, nitrates_max=42, pesticides_max=0.22)
TARIFS = dict(coagulant=2.80, cap=22.0, chlore=9.50, sel=0.90, sel_kg_m3=0.25, kwh=1.1)

# Charte graphique (palette validée daltonisme)
COULEURS = {
    "surface": "#fcfcfb", "encre": "#0b0b0b", "encre_secondaire": "#52514e", "encre_discrete": "#898781",
    "grille": "#e1e0d9", "axe": "#c3c2b7",
    "serie_1": "#2a78d6", "serie_2": "#eb6834", "serie_3": "#1baf7a", "serie_4": "#eda100",
    "critique": "#d03b3b", "bon": "#0ca30c",
}

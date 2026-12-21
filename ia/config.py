"""Paramètres centralisés : reproductibilité, découpages, hyperparamètres, charte graphique."""
import os
from pathlib import Path

os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "2")      # TensorFlow silencieux
os.environ.setdefault("TF_ENABLE_ONEDNN_OPTS", "0")     # résultats numériquement reproductibles

RACINE = Path(__file__).resolve().parent
DOSSIER_RESULTATS = RACINE / "resultats"
DOSSIER_DEMO = RACINE / "donnees_demo"

GRAINE = 42
PART_TEST = 0.20                 # les 20 % les plus récents servent au test (séries temporelles)
PART_VALIDATION = 0.15           # fin de la période d'apprentissage : arrêt précoce / choix de modèle

HYPERPARAMETRES = {
    "MLP_CONSO": dict(couches=[64, 32], dropout=0.10, taux_apprentissage=1e-3, lot=64, epoques_max=300, patience=20),
    "LSTM_APPORT": dict(fenetre_jours=14, unites=32, dense=16, taux_apprentissage=1e-3, lot=32, epoques_max=150, patience=15),
    "GRU_APPORT": dict(fenetre_jours=14, unites=32, dense=16, taux_apprentissage=1e-3, lot=32, epoques_max=150, patience=15),
    "CNN_APPORT": dict(fenetre_jours=14, unites=32, dense=16, taux_apprentissage=1e-3, lot=32, epoques_max=150, patience=15),
    "NBM_FUITES": dict(couches=[32, 16], taux_apprentissage=1e-3, lot=128, epoques_max=200, patience=15,
                       centile_seuil=97.5, part_ecartee_pct=10, part_apprentissage=0.70, lissage_jours=2),
    "MLP_QUALITE": dict(couches=[32, 16], dropout=0.20, taux_apprentissage=1e-3, lot=256, epoques_max=150, patience=15,
                        beta=2, part_test=0.25),
    "TRANSFO_CONSO_7J": dict(fenetre=28, horizon=7, d_modele=32, tetes=2, ff=64, blocs=2, dropout=0.10,
                             taux_apprentissage=1e-3, lot=64, epoques_max=120, patience=12),
    "AE_COMPTEURS": dict(mois=24, mois_reference=4, couches=[12, 4], taux_apprentissage=2e-3, lot=64, epoques_max=200,
                         patience=15, part_ecartee_pct=5, centile_seuil=97.5, nb_segments=3),
}

# Charte graphique (palette de référence validée daltonisme ; voir docs/)
COULEURS = {
    "surface": "#fcfcfb", "encre": "#0b0b0b", "encre_secondaire": "#52514e", "encre_discrete": "#898781",
    "grille": "#e1e0d9", "axe": "#c3c2b7",
    "serie_1": "#2a78d6", "serie_2": "#eb6834", "serie_3": "#1baf7a", "serie_4": "#eda100",
    "critique": "#d03b3b", "bon": "#0ca30c",
}

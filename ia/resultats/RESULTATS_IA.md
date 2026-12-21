# Résultats de l'IA — partie 5 — mis à jour le 21/12/2026 17:13

Données **synthétiques** générées par `database/10_generation_donnees.sql` (vérité terrain connue). Chaque modèle est comparé à une référence simple sur une période de test **postérieure** à l'apprentissage. Quand l'IA ne bat pas la référence, le verdict le dit.

| Sous-partie | Modèle | Métrique | IA | Référence | Valeur réf. | Verdict |
|---|---|---|---|---|---|---|
| 5.1 | GRU_QUALITE (production) | Erreur normalisée moyenne (3 paramètres x J+1..J+3, MAE / moyenne) | **0.1786** | Persistance | 0.2188 | Meilleur que la persistance (+18%) |
| 5.1 | LSTM_QUALITE | Erreur normalisée moyenne (3 paramètres x J+1..J+3, MAE / moyenne) | **0.1801** | Persistance | 0.2188 | Meilleur que la persistance (+18%) |
| 5.1 | NBM_POLLUTION (production) | F1 par épisode de pollution (test) | **0.865** | Règle T-SQL (écart-réduit >= 4) | 0.777 | Meilleur que la règle (+11%) |
| 5.1 | MLP_TRACAGE (production) | Bonne source du premier coup, sur tous les passages réels de panache | **0.836** | Similarité cosinus (T-SQL) | 0.742 | Meilleur que la similarité cosinus (+13%) |
| 5.1 | GRU_BLOOM (production) | MAE chlorophylle a J+7 (µg/L) | **0.815** | Persistance | 1.148 | Meilleur que la persistance (+29%) |
| 5.1 | MLP_ECOLI (production) | F2 contamination fécale (test) | **0.709** | Régression logistique | 0.68 | Meilleur que la régression logistique (+4%) |
| 5.2 | MLP_PROCEDE (production) | Jours non conformes aux objectifs (test, rejoués dans le jumeau) | **7** | Doses de l'opérateur | 25 | Meilleur que l'opérateur (+72%) ; coût 0.589 contre 0.571 DH/m3 |
| 5.2 | AE_MAINTENANCE (production) | Pannes anticipées (hors apprentissage) | **1.0** | Alarme vibratoire ISO 10816 | 0.667 | Meilleur que l'alarme vibratoire (+50%) ; délai moyen 10.0 j contre 5.2 j |

## Détail des métriques

### GRU_QUALITE

- Apprentissage : 497 exemples, test : 107, époques : 43, durée : 5.5 s
- Écrit dans la base : {"id_entrainement": 7, "previsions": 963}

```json
{
  "metrique_principale": "Erreur normalisée moyenne (3 paramètres x J+1..J+3, MAE / moyenne)",
  "valeur_modele": 0.1786,
  "reference": "Persistance",
  "valeur_reference": 0.2188,
  "verdict": "Meilleur que la persistance (+18%)",
  "erreur_normalisee_ridge": 0.3357,
  "note": "La turbidité au captage dépend surtout de la pluie des jours suivants : sans prévision météorologique en entrée, aucune méthode ne bat nettement la persistance à J+1 sur ce paramètre. Le gain vient de l'ammonium et du COT, qui arrivent de l'amont avec un délai de 1 à 4 jours.",
  "mae_par_horizon": {
    "TURBIDITE_CAPTAGE": [
      1.8484,
      2.4157,
      2.8883
    ],
    "COT_CAPTAGE": [
      0.1717,
      0.1753,
      0.2035
    ],
    "AMMONIUM_CAPTAGE": [
      0.0202,
      0.0283,
      0.034
    ]
  },
  "mae_persistance": {
    "TURBIDITE_CAPTAGE": [
      1.8535,
      2.5176,
      2.9359
    ],
    "COT_CAPTAGE": [
      0.1708,
      0.2073,
      0.2505
    ],
    "AMMONIUM_CAPTAGE": [
      0.025,
      0.0418,
      0.0531
    ]
  },
  "mae_ridge": {
    "TURBIDITE_CAPTAGE": [
      2.3566,
      3.392,
      4.2789
    ],
    "COT_CAPTAGE": [
      0.1761,
      0.258,
      0.3039
    ],
    "AMMONIUM_CAPTAGE": [
      0.0425,
      0.0749,
      0.0886
    ]
  },
  "gain_vs_persistance_pct": {
    "TURBIDITE_CAPTAGE": 2.1,
    "COT_CAPTAGE": 12.4,
    "AMMONIUM_CAPTAGE": 31.2
  },
  "couverture_intervalle_90": 0.773,
  "score_validation": 0.2056,
  "choisi_en_production": true,
  "mae_reference": {
    "TURBIDITE_CAPTAGE": 1.8484,
    "COT_CAPTAGE": 0.1717,
    "AMMONIUM_CAPTAGE": 0.0202
  },
  "importance_stations": {
    "OER-AVAL-INDUS": 0.05476,
    "CAPTAGE-OER": 0.04111,
    "OER-AVAL-VILLE": 0.02541,
    "OER-AVAL-AGRI": 0.01835,
    "RET-SURFACE": 0.01638,
    "OER-AMONT": 0.00311,
    "Pluie": 0.00244
  },
  "mae_ridge_moyenne": {
    "TURBIDITE_CAPTAGE": 3.3425,
    "COT_CAPTAGE": 0.246,
    "AMMONIUM_CAPTAGE": 0.0687
  }
}
```

![qualite_turbidite_j1.png](qualite_turbidite_j1.png)
![qualite_horizons.png](qualite_horizons.png)
![qualite_ammonium.png](qualite_ammonium.png)
![qualite_importance.png](qualite_importance.png)

### LSTM_QUALITE

- Apprentissage : 497 exemples, test : 107, époques : 34, durée : 4.3 s
- Écrit dans la base : {"id_entrainement": 8}

```json
{
  "metrique_principale": "Erreur normalisée moyenne (3 paramètres x J+1..J+3, MAE / moyenne)",
  "valeur_modele": 0.1801,
  "reference": "Persistance",
  "valeur_reference": 0.2188,
  "verdict": "Meilleur que la persistance (+18%)",
  "erreur_normalisee_ridge": 0.3357,
  "note": "La turbidité au captage dépend surtout de la pluie des jours suivants : sans prévision météorologique en entrée, aucune méthode ne bat nettement la persistance à J+1 sur ce paramètre. Le gain vient de l'ammonium et du COT, qui arrivent de l'amont avec un délai de 1 à 4 jours.",
  "mae_par_horizon": {
    "TURBIDITE_CAPTAGE": [
      1.8513,
      2.4194,
      2.9239
    ],
    "COT_CAPTAGE": [
      0.1827,
      0.1899,
      0.1894
    ],
    "AMMONIUM_CAPTAGE": [
      0.0212,
      0.0289,
      0.033
    ]
  },
  "mae_persistance": {
    "TURBIDITE_CAPTAGE": [
      1.8535,
      2.5176,
      2.9359
    ],
    "COT_CAPTAGE": [
      0.1708,
      0.2073,
      0.2505
    ],
    "AMMONIUM_CAPTAGE": [
      0.025,
      0.0418,
      0.0531
    ]
  },
  "mae_ridge": {
    "TURBIDITE_CAPTAGE": [
      2.3566,
      3.392,
      4.2789
    ],
    "COT_CAPTAGE": [
      0.1761,
      0.258,
      0.3039
    ],
    "AMMONIUM_CAPTAGE": [
      0.0425,
      0.0749,
      0.0886
    ]
  },
  "gain_vs_persistance_pct": {
    "TURBIDITE_CAPTAGE": 1.5,
    "COT_CAPTAGE": 10.6,
    "AMMONIUM_CAPTAGE": 30.7
  },
  "couverture_intervalle_90": 0.788,
  "score_validation": 0.213,
  "choisi_en_production": false,
  "mae_reference": {
    "TURBIDITE_CAPTAGE": 1.8513,
    "COT_CAPTAGE": 0.1827,
    "AMMONIUM_CAPTAGE": 0.0212
  },
  "mae_ridge_moyenne": {
    "TURBIDITE_CAPTAGE": 3.3425,
    "COT_CAPTAGE": 0.246,
    "AMMONIUM_CAPTAGE": 0.0687
  }
}
```


### NBM_POLLUTION

- Apprentissage : 2807 exemples, test : 660, époques : 157, durée : 15.5 s
- Écrit dans la base : {"id_entrainement": 9, "scores": 660}

```json
{
  "metrique_principale": "F1 par épisode de pollution (test)",
  "valeur_modele": 0.865,
  "reference": "Règle T-SQL (écart-réduit >= 4)",
  "valeur_reference": 0.777,
  "verdict": "Meilleur que la règle (+11%)",
  "ia": {
    "episodes": 6,
    "episodes_detectes": 6,
    "rappel": 1.0,
    "detections": 21,
    "fausses_alertes": 5,
    "precision": 0.7619047619047619
  },
  "regle": {
    "episodes": 6,
    "episodes_detectes": 5,
    "rappel": 0.8333333333333334,
    "detections": 22,
    "fausses_alertes": 6,
    "precision": 0.7272727272727273
  },
  "ia_plus_regle": {
    "episodes": 6,
    "episodes_detectes": 6,
    "rappel": 1.0,
    "detections": 29,
    "fausses_alertes": 11,
    "precision": 0.6206896551724138
  },
  "f1_ia_plus_regle": 0.766,
  "chaine_ia_filtre_bassin": {
    "episodes": 6,
    "episodes_detectes": 6,
    "rappel": 1.0,
    "detections": 17,
    "fausses_alertes": 1,
    "precision": 0.9411764705882353
  },
  "f1_chaine": 0.97,
  "seuil_score_brut": 7.351,
  "jours_ecartes_pct": 8,
  "mae_normalisee_validation": 0.4379
}
```

![pollution_chronologie_indus.png](pollution_chronologie_indus.png)
![pollution_chronologie_ville.png](pollution_chronologie_ville.png)
![pollution_comparaison.png](pollution_comparaison.png)

### MLP_TRACAGE

- Apprentissage : 14000 exemples, test : 476, époques : 80, durée : 13.9 s
- Écrit dans la base : {"id_entrainement": 10, "tracages": 121}

```json
{
  "metrique_principale": "Bonne source du premier coup, sur tous les passages réels de panache",
  "valeur_modele": 0.836,
  "reference": "Similarité cosinus (T-SQL)",
  "valeur_reference": 0.742,
  "verdict": "Meilleur que la similarité cosinus (+13%)",
  "jours_de_passage_evalues": 476,
  "anomalies_detectees": {
    "n": 358,
    "ia": 0.874,
    "cosinus": 0.869,
    "top2_ia": 0.95
  },
  "periode_test": {
    "n": 40,
    "ia": 0.75,
    "cosinus": 0.75
  },
  "par_source": {
    "ELEVAGE": {
      "n": 54,
      "ia": 0.741,
      "cosinus": 0.685
    },
    "PERIM-IRRIGUE": {
      "n": 122,
      "ia": 0.885,
      "cosinus": 0.803
    },
    "REJETS-DOUARS": {
      "n": 18,
      "ia": 0.722,
      "cosinus": 0.333
    },
    "STEP-VILLE": {
      "n": 58,
      "ia": 0.569,
      "cosinus": 0.466
    },
    "SUCRERIE": {
      "n": 80,
      "ia": 0.912,
      "cosinus": 0.863
    },
    "TANNERIE": {
      "n": 116,
      "ia": 0.897,
      "cosinus": 0.802
    },
    "ZI-METAUX": {
      "n": 28,
      "ia": 0.964,
      "cosinus": 0.821
    }
  },
  "exactitude_synthetique_validation": 0.933,
  "exemples_synthetiques": 14000
}
```

![tracage_confusion.png](tracage_confusion.png)
![tracage_comparaison.png](tracage_comparaison.png)

### GRU_BLOOM

- Apprentissage : 490 exemples, test : 103, époques : 119, durée : 14.4 s
- Écrit dans la base : {"id_entrainement": 11, "previsions": 721}

```json
{
  "metrique_principale": "MAE chlorophylle a J+7 (µg/L)",
  "valeur_modele": 0.815,
  "reference": "Persistance",
  "valeur_reference": 1.148,
  "verdict": "Meilleur que la persistance (+29%)",
  "mae_par_horizon": [
    0.738,
    0.76,
    0.713,
    0.869,
    0.854,
    0.77,
    0.815
  ],
  "mae_persistance": [
    0.784,
    0.819,
    0.823,
    1.043,
    0.993,
    1.105,
    1.148
  ],
  "mae_ridge": [
    0.704,
    0.751,
    0.767,
    0.954,
    0.941,
    1.015,
    1.049
  ],
  "alerte_j7_ia": {
    "efflorescences": 4,
    "anticipees": 1,
    "fausses_alertes": 4,
    "rappel": 0.25
  },
  "alerte_j7_persistance": {
    "efflorescences": 4,
    "anticipees": 1,
    "fausses_alertes": 3,
    "rappel": 0.25
  },
  "seuil_bloom_ug_l": 25.0,
  "mae_reference": {
    "CHLOROPHYLLE_RETENUE": 0.8153
  }
}
```

![bloom_j7.png](bloom_j7.png)
![bloom_horizons.png](bloom_horizons.png)

### MLP_ECOLI

- Apprentissage : 390 exemples, test : 163, époques : 82, durée : 6.3 s
- Écrit dans la base : {"id_entrainement": 12, "previsions": 660}

```json
{
  "metrique_principale": "F2 contamination fécale (test)",
  "valeur_modele": 0.709,
  "reference": "Régression logistique",
  "valeur_reference": 0.68,
  "verdict": "Meilleur que la régression logistique (+4%)",
  "mlp": {
    "seuil": 0.16,
    "auc": 0.919,
    "f2": 0.709,
    "rappel": 0.905,
    "precision": 0.38,
    "prelevements_declenches": 50
  },
  "logistique": {
    "seuil": 0.28,
    "auc": 0.915,
    "f2": 0.68,
    "rappel": 0.81,
    "precision": 0.415,
    "prelevements_declenches": 41
  },
  "positifs_test": 21,
  "echantillons_test": 163,
  "taux_positifs_apprentissage": 0.195,
  "note": "Le seuil de décision est choisi sur la validation puis figé ; SEUIL_RISQUE_ECOLI (ref.Parametre) l'applique en production.",
  "importance_variables": {
    "ammonium_mg_l": 0.19805,
    "pluie": 0.06673,
    "conductivite_us": 0.06671,
    "nitrates_mg_l": 0.02761,
    "position": 0.01773,
    "saison": 0.00894,
    "turb_var": 0.00799,
    "cot_mg_l": 0.00627,
    "temperature_c": 0.005,
    "turbidite_ntu": 0.00376,
    "oxygene_mg_l": 0.0023
  }
}
```

![ecoli_importance.png](ecoli_importance.png)
![ecoli_roc.png](ecoli_roc.png)
![ecoli_confusion.png](ecoli_confusion.png)

### MLP_PROCEDE

- Apprentissage : 510 exemples, test : 110, époques : 256, durée : 22.1 s
- Écrit dans la base : {"id_entrainement": 13, "recommandations": 110}

```json
{
  "metrique_principale": "Jours non conformes aux objectifs (test, rejoués dans le jumeau)",
  "valeur_modele": 7,
  "reference": "Doses de l'opérateur",
  "valeur_reference": 25,
  "verdict": "Meilleur que l'opérateur (+72%) ; coût 0.589 contre 0.571 DH/m3",
  "bilan": {
    "operateur": {
      "jours_avec_violation": 25,
      "violations_par_type": {
        "turbidite": 11,
        "chlore_insuffisant": 5,
        "chlore_excessif": 5,
        "thm": 2,
        "aluminium": 0,
        "pesticides": 6
      },
      "cout_moyen_dh_m3": 0.5711,
      "cout_total_dh": 11247234.0,
      "thm_moyen": 45.0,
      "chlore_moyen": 0.632
    },
    "regle": {
      "jours_avec_violation": 46,
      "violations_par_type": {
        "turbidite": 19,
        "chlore_insuffisant": 39,
        "chlore_excessif": 2,
        "thm": 2,
        "aluminium": 0,
        "pesticides": 3
      },
      "cout_moyen_dh_m3": 0.5237,
      "cout_total_dh": 10318683.0,
      "thm_moyen": 43.0,
      "chlore_moyen": 0.346
    },
    "ia": {
      "jours_avec_violation": 7,
      "violations_par_type": {
        "turbidite": 6,
        "chlore_insuffisant": 1,
        "chlore_excessif": 0,
        "thm": 0,
        "aluminium": 0,
        "pesticides": 0
      },
      "cout_moyen_dh_m3": 0.5894,
      "cout_total_dh": 11572118.0,
      "thm_moyen": 43.4,
      "chlore_moyen": 0.467
    }
  },
  "economie_vs_operateur_dh": -324884.0,
  "jours_test": 110,
  "jours_sans_solution_dans_les_marges": 18,
  "mae_modele_procede": {
    "turbidite_traitee": 0.0156,
    "chlore_residuel_mg_l": 0.0403,
    "aluminium_ug_l": 1.9454,
    "thm_ug_l": 2.2062,
    "pesticides_traite_ug_l": 0.0125,
    "cot_traite": 0.0195
  },
  "mae_ridge": {
    "turbidite_traitee": 0.0221,
    "chlore_residuel_mg_l": 0.0402,
    "aluminium_ug_l": 3.7905,
    "thm_ug_l": 2.2975,
    "pesticides_traite_ug_l": 0.0392,
    "cot_traite": 0.0232
  },
  "zone_de_confiance": {
    "ratio_coagulant": [
      0.909,
      1.34
    ],
    "cap": [
      0.0,
      10.0,
      20.0,
      30.0
    ],
    "chlore": [
      1.91,
      5.49
    ]
  },
  "lecture": "L'IA dépense un peu plus de charbon actif les jours de pesticides élevés (objectif 0,1 µg/L par substance) et ajuste le chlore à la demande : elle supprime les dépassements pesticides et chlore de l'opérateur. Les jours restants hors objectif sont des turbidités brutes extrêmes que la zone de confiance ne permet pas de traiter.",
  "station_souterraine": "Non optimisée : doses quasi constantes dans l'historique (dénitratation 45 +/- 3 %), effet non identifiable.",
  "duree_optimisation_s": 4.9
}
```

![procede_thm.png](procede_thm.png)
![procede_chlore.png](procede_chlore.png)
![procede_bilan.png](procede_bilan.png)

### AE_MAINTENANCE

- Apprentissage : 4200 exemples, test : 1980, époques : 250, durée : 27.6 s
- Écrit dans la base : {"id_entrainement": 14, "scores": 990}

```json
{
  "metrique_principale": "Pannes anticipées (hors apprentissage)",
  "valeur_modele": 1.0,
  "reference": "Alarme vibratoire ISO 10816",
  "valeur_reference": 0.667,
  "verdict": "Meilleur que l'alarme vibratoire (+50%) ; délai moyen 10.0 j contre 5.2 j",
  "ia": {
    "pannes": 6,
    "anticipees": 6,
    "rappel": 1.0,
    "delai_moyen_j": 10.0,
    "fausses_alertes": 3
  },
  "regle": {
    "pannes": 6,
    "anticipees": 4,
    "rappel": 0.667,
    "delai_moyen_j": 5.2,
    "fausses_alertes": 1
  },
  "seuil_score": 0.61918,
  "equipements": 9,
  "periode_evaluee": "2026-05-15 -> fin (validation + test, jamais vue à l'apprentissage)"
}
```

![maintenance_chronologie.png](maintenance_chronologie.png)
![maintenance_comparaison.png](maintenance_comparaison.png)

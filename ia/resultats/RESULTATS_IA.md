# Résultats de l'IA — mis à jour le 20/12/2026 18:27

Données **synthétiques** : avec des mesures réelles, les erreurs seront plus grandes. Chaque déploiement régénère des données aléatoires : les valeurs varient légèrement d'une exécution à l'autre.

| Modèle | Métrique | Réseau | Référence | Valeur réf. | Verdict | Entraîné le |
|---|---|---|---|---|---|---|
| MLP_CONSO | MAPE (%) | **4.325** | Régression linéaire (Ridge) | 7.271 | MLP meilleur que toutes les références | 20/12/2026 18:27 |
| TRANSFO_CONSO_7J | MAPE médiane J+1..J+7 (%) | **5.904** | Ridge multi-sorties | 6.591 | Transformer meilleur que les références | 20/12/2026 18:27 |
| GRU_APPORT | MAE (Mm³/jour) | **0.03127** | Naïve (J = J-1) | 0.09357 | retenu — meilleur que la référence naïve | 20/12/2026 18:27 |
| LSTM_APPORT | MAE (Mm³/jour) | **0.02849** | Naïve (J = J-1) | 0.09357 | non retenu — meilleur que la référence naïve | 20/12/2026 18:27 |
| CNN_APPORT | MAE (Mm³/jour) | **0.09164** | Naïve (J = J-1) | 0.09357 | non retenu — meilleur que la référence naïve | 20/12/2026 18:27 |
| NBM_FUITES | F1 (jours de fuite) | **0.7773** | Règle fixe : débit de nuit > 110 % | 0.655 | Réseau meilleur que la règle fixe | 20/12/2026 18:27 |
| AE_COMPTEURS | ROC-AUC (classement des contrôles) | **0.9991** | Règle : 3 derniers mois vs l'an dernier (±60 %) | 0.8333 | Autoencodeur meilleur : il classe toutes les anomalies, la règle plafonne à 67% même sans limite de contrôles | 20/12/2026 18:27 |
| MLP_QUALITE | ROC-AUC | **0.9102** | Régression logistique | 0.9237 | Régression logistique au moins aussi bonne : relation presque linéaire | 20/12/2026 18:27 |

## Détail des métriques

### MLP_CONSO

- Apprentissage : 4046 exemples, test : 1015, époques : 70, durée : 47.8 s
- Écrit dans la base : entraînement n° 5, 1022 prévisions, 0 scores

```json
{
  "metrique_principale": "MAPE (%)",
  "valeur_modele": 4.325,
  "reference": "Régression linéaire (Ridge)",
  "valeur_reference": 7.271,
  "verdict": "MLP meilleur que toutes les références",
  "gain_vs_naif_pct": 55.9,
  "mape_par_methode": {
    "Réseau de neurones (MLP)": 4.325,
    "Régression linéaire (Ridge)": 7.271,
    "Saisonnière (J-7)": 8.513,
    "Naïve (J-1)": 9.816
  },
  "r2": 0.9923,
  "mae_m3": 13717.8,
  "intervalle_90": {
    "quantile_bas": -0.0376,
    "quantile_haut": 0.0769,
    "couverture_test_pct": 80.9
  },
  "mape_par_zone": {
    "Béni Mellal": 3.24,
    "Casablanca": 3.72,
    "Grand Agadir": 3.58,
    "Périmètre irrigué Chtouka": 4.14,
    "Périmètre irrigué Doukkala": 5.02,
    "Périmètre irrigué Tadla": 6.54,
    "Zone industrielle Aït Melloul": 4.04
  },
  "mape_naif_par_zone": {
    "Béni Mellal": 4.89,
    "Casablanca": 5.08,
    "Grand Agadir": 5.65,
    "Périmètre irrigué Chtouka": 9.91,
    "Périmètre irrigué Doukkala": 11.78,
    "Périmètre irrigué Tadla": 12.04,
    "Zone industrielle Aït Melloul": 19.36
  },
  "periode_test_debut": "2026-07-28",
  "importance_variables": {
    "temperature": 19.40101,
    "type de zone": 13.62886,
    "conso_j7": 4.19883,
    "conso_moy7": 2.9313,
    "jour de la semaine": 2.42046,
    "conso_j1": 0.87504,
    "ferie": 0.5222,
    "saison (mois)": 0.08756,
    "ramadan": 0.0,
    "pluie": -0.10074
  },
  "validation_croisee": {
    "plis": [
      {
        "debut_test": "2025-12-23",
        "mape_mlp": 5.077,
        "mape_ridge": 10.432
      },
      {
        "debut_test": "2026-04-10",
        "mape_mlp": 2.907,
        "mape_ridge": 5.968
      },
      {
        "debut_test": "2026-07-28",
        "mape_mlp": 4.222,
        "mape_ridge": 6.323
      }
    ],
    "mape_mlp_moyenne": 4.069,
    "mape_mlp_ecart_type": 0.893,
    "mape_ridge_moyenne": 7.574,
    "mlp_meilleur_sur_tous_les_plis": true
  },
  "mape_reference_derive": 4.325
}
```

![conso_reel_vs_prevu.png](conso_reel_vs_prevu.png)
![conso_comparaison.png](conso_comparaison.png)
![conso_importance.png](conso_importance.png)

### TRANSFO_CONSO_7J

- Apprentissage : 3273 exemples, test : 980, époques : 76, durée : 62.3 s
- Écrit dans la base : entraînement n° 6, 49 prévisions, 0 scores

```json
{
  "metrique_principale": "MAPE médiane J+1..J+7 (%)",
  "valeur_modele": 5.904,
  "reference": "Ridge multi-sorties",
  "valeur_reference": 6.591,
  "verdict": "Transformer meilleur que les références",
  "mape_par_horizon": {
    "J+1": 5.514,
    "J+2": 6.18,
    "J+3": 6.11,
    "J+4": 5.964,
    "J+5": 5.638,
    "J+6": 5.761,
    "J+7": 6.162
  },
  "mape_reference_par_horizon": {
    "Saisonnière (J-7)": [
      8.501,
      8.502,
      8.508,
      8.515,
      8.452,
      8.498,
      8.539
    ],
    "Ridge multi-sorties": [
      6.635,
      6.635,
      6.641,
      6.618,
      6.525,
      6.47,
      6.612
    ]
  },
  "couverture_10_90_pct": 76.2,
  "couverture_visee_pct": 80.0,
  "largeur_moyenne_intervalle_pct": 19.8,
  "perte_pinball": 0.01154,
  "mape_reference_derive": 5.514,
  "periode_test_debut": "2026-07-27"
}
```

![horizon_eventail.png](horizon_eventail.png)
![horizon_erreurs.png](horizon_erreurs.png)

### GRU_APPORT

- Apprentissage : 1454 exemples, test : 438, époques : 106, durée : 21.7 s
- Écrit dans la base : entraînement n° 8, 3 prévisions, 0 scores

```json
{
  "metrique_principale": "MAE (Mm³/jour)",
  "valeur_modele": 0.03127,
  "reference": "Naïve (J = J-1)",
  "valeur_reference": 0.09357,
  "verdict": "retenu — meilleur que la référence naïve",
  "retenu": true,
  "mae_validation_normalisee": 0.03311,
  "r2_global": 0.9809,
  "par_barrage": {
    "Al Massira": {
      "mae": 0.04795,
      "mae_naif": 0.18011,
      "r2": 0.9821
    },
    "Bin El Ouidane": {
      "mae": 0.04109,
      "mae_naif": 0.08079,
      "r2": 0.9116
    },
    "Youssef Ben Tachfine": {
      "mae": 0.00477,
      "mae_naif": 0.01982,
      "r2": 0.9892
    }
  },
  "periode_test_debut": "2026-07-27"
}
```

![apports_reel_vs_prevu.png](apports_reel_vs_prevu.png)
![apports_comparaison.png](apports_comparaison.png)

### LSTM_APPORT

- Apprentissage : 1454 exemples, test : 438, époques : 59, durée : 12.2 s
- Écrit dans la base : entraînement n° 7, 0 prévisions, 0 scores

```json
{
  "metrique_principale": "MAE (Mm³/jour)",
  "valeur_modele": 0.02849,
  "reference": "Naïve (J = J-1)",
  "valeur_reference": 0.09357,
  "verdict": "non retenu — meilleur que la référence naïve",
  "retenu": false,
  "mae_validation_normalisee": 0.03984,
  "r2_global": 0.9865,
  "par_barrage": {
    "Al Massira": {
      "mae": 0.03802,
      "mae_naif": 0.18011,
      "r2": 0.9883
    },
    "Bin El Ouidane": {
      "mae": 0.04155,
      "mae_naif": 0.08079,
      "r2": 0.9304
    },
    "Youssef Ben Tachfine": {
      "mae": 0.0059,
      "mae_naif": 0.01982,
      "r2": 0.9843
    }
  },
  "periode_test_debut": "2026-07-27"
}
```


### CNN_APPORT

- Apprentissage : 1454 exemples, test : 438, époques : 17, durée : 3.3 s
- Écrit dans la base : entraînement n° 9, 0 prévisions, 0 scores

```json
{
  "metrique_principale": "MAE (Mm³/jour)",
  "valeur_modele": 0.09164,
  "reference": "Naïve (J = J-1)",
  "valeur_reference": 0.09357,
  "verdict": "non retenu — meilleur que la référence naïve",
  "retenu": false,
  "mae_validation_normalisee": 0.07468,
  "r2_global": 0.7835,
  "par_barrage": {
    "Al Massira": {
      "mae": 0.18106,
      "mae_naif": 0.18011,
      "r2": 0.7047
    },
    "Bin El Ouidane": {
      "mae": 0.0716,
      "mae_naif": 0.08079,
      "r2": 0.7202
    },
    "Youssef Ben Tachfine": {
      "mae": 0.02224,
      "mae_naif": 0.01982,
      "r2": 0.7224
    }
  },
  "periode_test_debut": "2026-07-27"
}
```


### NBM_FUITES

- Apprentissage : 4131 exemples, test : 1980, époques : 31, durée : 7.3 s
- Écrit dans la base : entraînement n° 10, 0 prévisions, 6570 scores

```json
{
  "metrique_principale": "F1 (jours de fuite)",
  "valeur_modele": 0.7773,
  "reference": "Règle fixe : débit de nuit > 110 %",
  "valeur_reference": 0.655,
  "verdict": "Réseau meilleur que la règle fixe",
  "precision": 0.692,
  "rappel": 0.8865,
  "roc_auc": 0.9681,
  "regle_precision": 0.7134,
  "regle_rappel": 0.6054,
  "fausses_alertes_chaleur_ramadan": {
    "regle": 43,
    "reseau": 27,
    "jours_concernes": 320
  },
  "episodes_fuite_test": 14,
  "episodes_detectes": 14,
  "episodes_detectes_regle": 11,
  "delai_detection_moyen_j": 0.71,
  "seuil_score": 5.0752,
  "centile_seuil": 97.5,
  "jours_test": 1980,
  "jours_fuite_test": 185,
  "periode_test_debut": "2026-05-14"
}
```

![fuites_chronologie.png](fuites_chronologie.png)
![fuites_distribution.png](fuites_distribution.png)

### AE_COMPTEURS

- Apprentissage : 2565 exemples, test : 2700, époques : 141, durée : 28.6 s
- Écrit dans la base : entraînement n° 12, 0 prévisions, 2700 scores

```json
{
  "metrique_principale": "ROC-AUC (classement des contrôles)",
  "valeur_modele": 0.9991,
  "reference": "Règle : 3 derniers mois vs l'an dernier (±60 %)",
  "valeur_reference": 0.8333,
  "verdict": "Autoencodeur meilleur : il classe toutes les anomalies, la règle plafonne à 67% même sans limite de contrôles",
  "rappel_budget_egal": 0.6667,
  "regle_rappel_maximal": 0.6667,
  "budget_regle_controles": 74,
  "precision_budget_egal": 1.0,
  "controles_pour_95pct_anomalies": 106,
  "f1_seuil_par_defaut": 0.7509,
  "regle_f1": 0.8,
  "precision": 0.6044,
  "rappel": 0.991,
  "roc_auc": 0.9991,
  "regle_precision": 1.0,
  "regle_rappel": 0.6667,
  "rappel_par_type": {
    "COMPTEUR_BLOQUE": {
      "reseau": 1.0,
      "regle": 0.75,
      "effectif": 48
    },
    "FUITE_APRES_COMPTEUR": {
      "reseau": 0.971,
      "regle": 0.629,
      "effectif": 35
    },
    "FRAUDE": {
      "reseau": 1.0,
      "regle": 0.571,
      "effectif": 28
    }
  },
  "type_correctement_identifie_pct": 88.2,
  "abonnes_analyses": 2700,
  "anomalies_reelles": 111,
  "suspects": 182,
  "enjeu_total_suspects_dh_an": 101790.0,
  "segments": {
    "0": {
      "abonnes": 871,
      "conso_moyenne_m3_mois": 16.5,
      "amplitude_saisonniere": 1.26
    },
    "1": {
      "abonnes": 923,
      "conso_moyenne_m3_mois": 14.9,
      "amplitude_saisonniere": 1.25
    },
    "2": {
      "abonnes": 724,
      "conso_moyenne_m3_mois": 15.1,
      "amplitude_saisonniere": 1.25
    }
  },
  "seuil_score": 0.16095,
  "periodes": [
    "2024-12-01",
    "2026-11-01"
  ]
}
```

![compteurs_profils.png](compteurs_profils.png)
![compteurs_distribution.png](compteurs_distribution.png)

### MLP_QUALITE

- Apprentissage : 7644 exemples, test : 2548, époques : 82, durée : 10.6 s
- Écrit dans la base : entraînement n° 11, 28 prévisions, 0 scores

```json
{
  "metrique_principale": "ROC-AUC",
  "valeur_modele": 0.9102,
  "reference": "Régression logistique",
  "valeur_reference": 0.9237,
  "verdict": "Régression logistique au moins aussi bonne : relation presque linéaire",
  "pr_auc": 0.5166,
  "seuil_decision": 0.9271,
  "critere_seuil": "F2 maximal sur la validation",
  "f2": 0.5152,
  "regle_f2": 0.5819,
  "precision": 0.5152,
  "rappel": 0.5152,
  "f1": 0.5152,
  "matrice_confusion": {
    "vrais_negatifs": 2499,
    "fausses_alertes": 16,
    "contaminations_manquees": 16,
    "contaminations_detectees": 17
  },
  "comparaison_regle_metier": "La règle chlore/turbidité reste meilleure au point de fonctionnement : l'IA est conservée en COMPLÉMENT (classement des risques), pas en remplacement",
  "regle_metier": {
    "precision": 0.27,
    "rappel": 0.8182,
    "f1": 0.406
  },
  "taux_contamination_pct": 1.29,
  "analyses_en_attente_scorees": 28,
  "importance_variables": {
    "chlore": 0.3114,
    "nitrates": 0.05292,
    "turbidite": 0.05291,
    "type de point": 0.01422,
    "pluie_3j": 0.00586,
    "temperature": 0.00411,
    "ph": 0.00015,
    "conductivite": -0.00492
  }
}
```

![qualite_roc.png](qualite_roc.png)
![qualite_confusion.png](qualite_confusion.png)
![qualite_importance.png](qualite_importance.png)

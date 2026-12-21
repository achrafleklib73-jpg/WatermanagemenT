# Architecture — SIGIE-Q (partie 5)

## 1. Vue d'ensemble

```mermaid
flowchart LR
    subgraph Terrain
        S[6 sondes en continu<br/>turbidité · conductivité · O2 · pH<br/>NO3 · NH4 · COT · chlorophylle · phycocyanine]
        L[Laboratoire<br/>27 paramètres : physico-chimie,<br/>microbiologie, métaux, pesticides, PFAS]
        M[Météo<br/>pluie · température · ensoleillement]
        X[Station de traitement<br/>exploitation, équipements, pannes]
        R[Réseau<br/>chlore au robinet, plaintes]
    end
    subgraph DB[SQL Server — base QualiteEau]
        direction TB
        Q[Qualité des données<br/>triggers de plausibilité et de conformité]
        D51[5.1 Détection · traçage · propagation<br/>eutrophisation · risque microbiologique]
        D52[5.2 Dosage · jumeau numérique · conformité<br/>maintenance · traçabilité vers le robinet]
        P[Pilotage<br/>alertes · incidents · interventions · notifications]
    end
    S & L & M & X & R --> Q
    DB -- procédures d'export --> IA[8 réseaux de neurones<br/>GRU · LSTM · MLP · autoencodeur]
    IA -- JSON : prévisions, scores,<br/>traçages, recommandations --> DB
    DB --> W[Plateforme web<br/>10 onglets + rapport]
```

## 2. Le lien entre 5.1 et 5.2

La partie 5 demande que l'optimisation de la station **intègre les prévisions de la surveillance**. Ce lien
est la procédure `traitement.sp_AnticiperEauBrute`.

1. Le GRU prévoit la turbidité, le COT et l'ammonium au captage à J+1, J+2 et J+3.
2. Les incidents de pollution ouverts donnent la date d'arrivée prévue du panache au captage, avec son atténuation.
3. Le GRU d'efflorescence prévoit la chlorophylle de la retenue à J+7.
4. La procédure en déduit un plan pour la station : dose de coagulant conseillée, charbon actif, chloration
   renforcée, et **fermeture préventive de la prise d'eau** si une pollution industrielle critique arrive.
5. Le plan produit des alertes et des interventions d'ajustement du traitement.

## 3. Schémas de la base

| Schéma | Contenu |
|---|---|
| `ref` | paramètres de configuration, calendrier, paramètres de qualité, grilles de classes, normes (table temporelle) |
| `terrain` | bassin, masses d'eau, points de surveillance, sources de pollution et leurs signatures, graphe hydraulique |
| `mesure` | sondes, prélèvements, résultats d'analyse, météo, événements simulés (vérité terrain) |
| `traitement` | stations, étapes de la filière, réactifs, exploitation journalière, équipements, pannes, lots, recommandations |
| `reseau` | réservoirs, alimentation, secteurs, mesures au robinet |
| `pilotage` | alertes, incidents, propagation, interventions, abonnements, notifications |
| `ia` | modèles, entraînements, prévisions, scores d'anomalie, traçages |
| `audit`, `secu`, `test` | journal, erreurs, DDL ; périmètre RLS ; tests unitaires |

## 4. Traitement quotidien (`pilotage.sp_TraitementQuotidien`)

Les 11 étapes s'exécutent isolément, sont chronométrées et journalisées ; l'échec d'une étape n'arrête pas les autres.

| # | Étape | Sous-partie |
|---|---|---|
| 1 | Contrôle des données des capteurs (sonde muette) | 5.1 |
| 2 | Dépassements de normes (résultats de laboratoire) | 5.1 |
| 3 | Détection des pollutions, traçage, propagation, interventions | 5.1 |
| 4 | Alerte d'efflorescence anticipée | 5.1 |
| 5 | Risque de contamination fécale | 5.1 |
| 6 | Anticipation de l'eau brute pour la station | 5.1 → 5.2 |
| 7 | Recommandations de dosage (règle) | 5.2 |
| 8 | Maintenance prédictive | 5.2 |
| 9 | Évaluation des incidents (confirmation, fausse alerte) | 5.1 |
| 10 | Dérive des modèles d'IA | IA |
| 11 | Envoi des notifications | Pilotage |

## 5. Les modèles d'IA et leur place dans la chaîne

| Modèle | Entrée | Sortie écrite dans la base | Utilisée par |
|---|---|---|---|
| `GRU_QUALITE` / `LSTM_QUALITE` | 14 j × 6 sondes × 4 grandeurs + pluie | `ia.Prevision` (TURBIDITE/COT/AMMONIUM_CAPTAGE, J+1..3) | `sp_AnticiperEauBrute`, `sp_SurveillerDerive` |
| `NBM_POLLUTION` | contexte du jour (point, pluie, saison…) | `ia.Score_Anomalie` (POINT) + empreinte JSON | `sp_DetecterPollutions` |
| `MLP_TRACAGE` | empreinte normalisée + position | `ia.Tracage` (3 sources les plus probables) | `sp_DetecterPollutions` |
| `GRU_BLOOM` | 21 j de retenue + météo | `ia.Prevision` (CHLOROPHYLLE_RETENUE, J+1..7) | `sp_DetecterEutrophisation`, `sp_AnticiperEauBrute` |
| `MLP_ECOLI` | sondes du jour + pluie | `ia.Prevision` (RISQUE_ECOLI) | `sp_AlerterRisqueMicrobio` |
| `MLP_PROCEDE` | eau brute + doses | `traitement.Recommandation_Dosage` (origine IA) | `v_Comparaison_Dosage`, `sp_BilanOptimisation` |
| `AE_MAINTENANCE` | 7 j × 4 capteurs par pompe | `ia.Score_Anomalie` (EQUIPEMENT) | `sp_PlanifierMaintenance` |

Chaque modèle a une **référence non-IA** (persistance, régression, règle T-SQL, alarme vibratoire, opérateur).
La règle reste active en **secours** : paramètre `MODE_DETECTION_POLLUTION`
(1 = règle seule, 2 = IA puis règle si l'IA n'a pas noté la journée, 3 = les deux).

Avant d'ouvrir un incident, `sp_DetecterPollutions` applique le filtre d'**épisode de bassin**. Le point de
référence amont n'a aucune source au-dessus de lui. S'il est lui-même anormal, l'écart vient de l'amont (crue,
ruissellement). Un point aval n'est alors retenu que si son score dépasse 1,5 fois celui de la référence
(paramètre `FACTEUR_EPISODE_BASSIN`). Un seul avis `EPISODE_BASSIN` est émis à la place des fausses pollutions.
Sur la période de test, l'orage du 20/12/2026 (34,5 mm) produisait 4 fausses pollutions. Le filtre les supprime sans
perdre d'épisode réel : précision des incidents 76 % → 94 %.

## 6. Sécurité

| Rôle | Peut | Ne peut pas |
|---|---|---|
| `role_laboratoire` | saisir et valider des prélèvements | modifier les normes, voir l'audit |
| `role_veille_qualite` | lire la surveillance, simuler des déversements | piloter la station |
| `role_exploitant` | exploiter **sa** station (RLS), décider des recommandations | voir l'autre station, lire l'audit |
| `role_data_scientist` | lire les exports, écrire les sorties de l'IA | modifier les mesures |
| `role_autorite_sanitaire` | lire conformité et traçabilité | modifier quoi que ce soit |
| `role_superviseur` | tout, y compris les contacts masqués (UNMASK) | — |

## 7. Arborescence

```
database/      00 à 10 : base, données ; 11 : tests unitaires ; 12 : scénarios de démonstration
ia/            config, données, modèles, tâches (7 tâches / 8 modèles), registre, tests
dashboard/     plateforme Flask (app.py, templates/index.html, rapport.html)
outils/        génération de la documentation depuis le catalogue
docs/          architecture, état de l'art, scénarios, guide de soutenance, dictionnaire (généré)
presentation/  présentation (anglais) et répartition des 9 membres (PDF)
deploy.ps1     déploiement complet en une commande
```

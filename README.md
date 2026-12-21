# SIGIE-Q — Surveillance prédictive de la qualité de l'eau et production adaptative d'eau potable

> **Partie 5** du programme *Smart Water*.
> **5.1** Surveillance prédictive multimodale de la qualité et traçabilité des pollutions.
> **5.2** Optimisation adaptative du captage, du traitement et de la production d'eau potable.
>
> Une base **SQL Server** avancée porte les règles, la traçabilité, la sécurité et les décisions. **8 réseaux de
> neurones** prévoient, détectent, tracent et optimisent. Chacun est comparé honnêtement à une méthode simple.

Projet académique : **Bases de données avancées (Transact-SQL)** et **Deep Learning**.
Les données sont **synthétiques** : un oued de 200 km, sa retenue, deux stations de traitement et quatre secteurs
de distribution, avec une **vérité terrain connue** (52 événements de pollution, 13 pannes). C'est ce qui permet
de mesurer objectivement la détection et le traçage.

---

## 1. Ce que demande la partie 5 et où le trouver

| Exigence du programme | Réalisation | Fichiers |
|---|---|---|
| Paramètres physico-chimiques, biologiques, microbiologiques | 27 paramètres, 10 grandeurs en continu, grilles de qualité à 5 classes, normes eau brute / eau potable | `02`, `ref.*` |
| Sondes, laboratoire, stations, base spatio-temporelle | 6 sondes, 13 points géolocalisés (PK, lat/long), 1 205 prélèvements, 22 900 résultats, météo | `01`, `10` |
| Lien avec les pollutions industrielles, agricoles, domestiques | 7 sources (STEP, sucrerie, tannerie, zone de métaux, périmètre irrigué, élevage, douars) avec leur empreinte | `terrain.Source_Pollution`, `Signature_Source` |
| Pollution chimique, biologique, micropolluants, métaux, nitrates, pesticides, contaminants émergents | Chrome, plomb, cadmium, arsenic, pesticides, PFAS, nitrates, ammonium, E. coli, entérocoques | `ref.Parametre_Qualite` |
| Efflorescences algales, eutrophisation | Chlorophylle a, phycocyanine, cyanobactéries, microcystine ; classes OCDE ; prévision à 7 jours | `sp_EtatTrophique`, `GRU_BLOOM` |
| Rejets anormaux et déversements | Règle T-SQL robuste à la pluie + modèle de comportement normal | `sp_DetecterPollutions`, `NBM_POLLUTION` |
| Prévision de la dégradation et de la propagation | Qualité au captage J+1..J+3, propagation vers l'aval (vitesse, atténuation, dilution) | `GRU_QUALITE`, `fn_PropagationDepuis` |
| Cartographie et traçage des sources | Carte des contaminations, graphe hydraulique, traçage par empreinte et par réseau de neurones | `sp_CarteContamination`, `MLP_TRACAGE` |
| Alertes pour gestionnaires et stations | Alertes dédoublonnées, abonnements, file de notifications, interventions | `pilotage.*` |
| Validation (analyses de laboratoire, événements historiques) | Sondes confrontées au laboratoire ; détection évaluée sur les événements simulés | `sp_ValiderSondesParLabo`, `v_Performance_Detection` |
| Station pilote ; données d'exploitation, énergie, sanitaires, consommables | 2 stations (surface, nappe), 1 460 journées, 13 équipements, 9 490 mesures, réactifs et énergie | `traitement.*` |
| Intégrer les prévisions de 5.1 | Plan d'anticipation de la station à partir des prévisions et des pollutions en approche | `sp_AnticiperEauBrute` |
| Eau brute → traitement → eau produite ; performance | Jumeau numérique de la filière + modèle de procédé appris | `fn_ModeleProcede`, `MLP_PROCEDE` |
| Optimisation de la filtration, désinfection, contrôle micro, sous contraintes énergie et consommables | Optimiseur au moindre coût sous contraintes de qualité avec marges, zone de confiance | `ia/taches/procede.py` |
| Anomalies, maintenance prédictive | Autoencodeur sur 7 jours de capteurs ; alarme vibratoire ISO 10816 en référence | `AE_MAINTENANCE`, `sp_PlanifierMaintenance` |
| Conformité aux normes | Lots de production, analyses réglementaires, chlore au robinet | `sp_ControleConformite` |
| Traçabilité de la ressource au réseau | Un secteur, un jour : chemin de l'eau, lots, pollutions amont, analyses au robinet | `reseau.sp_TracerEau` |
| Plateforme de supervision | Application web 10 onglets + rapport imprimable | `dashboard/` |

## 2. Architecture

```mermaid
flowchart LR
    T[Sondes · laboratoire · météo<br/>exploitation · équipements · réseau] --> DB
    subgraph DB[SQL Server — QualiteEau]
        direction TB
        A[5.1 détection · traçage · propagation<br/>eutrophisation · risque microbiologique]
        B[5.2 jumeau numérique · dosage · conformité<br/>maintenance · traçabilité]
        P[Pilotage : alertes · incidents · interventions]
    end
    DB -- exports --> IA[8 réseaux de neurones]
    IA -- prévisions, scores, traçages, recommandations (JSON) --> DB
    DB --> W[Plateforme web]
```

Détails : [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) · justification des choix : [docs/ETAT_DE_L_ART.md](docs/ETAT_DE_L_ART.md).

## 3. Résultats de l'IA (période de test, postérieure à l'apprentissage)

Découpage **chronologique** : 70 % apprentissage, 15 % validation, 15 % test (sept.–déc. 2026). Aucune donnée
de test n'a servi à choisir un modèle ou un seuil.

| Sous-partie | Modèle | Ce qu'il fait | Résultat IA | Référence non-IA |
|---|---|---|---|---|
| 5.1 | `GRU_QUALITE` | prévoit turbidité, COT, ammonium au captage, J+1 à J+3 | erreur normalisée **0,179** | persistance 0,219 (**+18 %**) |
| 5.1 | `LSTM_QUALITE` | même tâche, architecture concurrente | 0,180 (non retenu) | — |
| 5.1 | `NBM_POLLUTION` | détecte rejets et déversements (modèle de comportement normal) | F1 **0,865** (6/6 épisodes) | règle T-SQL 0,777 (5/6) |
| 5.1 | `MLP_TRACAGE` | désigne la source d'une pollution | **83,6 %** bonne source | similarité cosinus 74,2 % |
| 5.1 | `GRU_BLOOM` | prévoit la chlorophylle de la retenue à 7 jours | MAE J+7 **0,815 µg/L** | persistance 1,148 (**+29 %**) |
| 5.1 | `MLP_ECOLI` | estime le risque de contamination fécale sans attendre le labo | F2 **0,709** (AUC 0,92) | régression logistique 0,68 |
| 5.2 | `MLP_PROCEDE` | recommande les doses de coagulant, charbon actif, chlore | **7 jours** non conformes | opérateur 25 j, règle 46 j |
| 5.2 | `AE_MAINTENANCE` | anticipe les pannes de pompes et filtres | **6/6** pannes, 10 j d'avance | alarme vibratoire 4/6, 5 j |

**Chaîne complète en base** (période de test, rejouée jour par jour par `ia.sp_RejouerDetection`) : les 6 épisodes
de pollution sont détectés. 17 incidents sont ouverts, dont 16 correspondent à une vraie pollution (**94 %**).
La source est trouvée pour 5 épisodes sur 6 dès la première détection. Sur les deux années, `v_Performance_Detection`
donne 46 événements sur 52 détectés (88,5 %), une précision de 95 %, un délai moyen de 0,6 jour et la bonne source
pour 91 % des événements détectés. Sept orages y sont reconnus comme épisodes de bassin plutôt que comme pollutions.

Ce qu'il faut savoir pour lire ces chiffres :
- **Optimisation des doses** : l'IA coûte 3 % de plus que l'opérateur (0,589 contre 0,571 DH/m³). En échange, elle
  divise par 3,6 les jours hors objectif, notamment lors des pics de pesticides (6 jours → 0). La règle simple est la
  moins chère mais la moins sûre. L'objectif retenu est la conformité, le coût vient ensuite.
- **Maintenance** : le seuil a été réglé à 99,5 % pour ramener les fausses alarmes de 6 à 3. Les pannes servant à ce
  réglage ne sont pas dans l'apprentissage, mais elles ne forment pas non plus un test totalement indépendant.
- **Turbidité** : sur ce paramètre seul, le GRU fait à peine mieux que la persistance (voir les limites).

Détail complet et graphiques : [ia/resultats/RESULTATS_IA.md](ia/resultats/RESULTATS_IA.md).

## 4. Installation et lancement

Prérequis : **SQL Server 2022 ou plus récent** (Express suffit), `sqlcmd`, **Python 3.11** et le pilote ODBC 18.

```powershell
py -3.11 -m pip install -r ia\requirements.txt
.\deploy.ps1                                   # base + tests + IA + documentation (5 à 10 minutes)
py -3.11 dashboard\app.py                      # puis ouvrir http://127.0.0.1:5000
```

Options : `.\deploy.ps1 -Serveur "MONPC\SQLEXPRESS"`, `-SansIA`, `-AvecScenarios`.
Sans SQL Server, l'IA tourne sur l'instantané CSV : `py -3.11 -m ia.main --source csv --sans-ecriture`.

## 5. Contenu du dépôt

| Dossier | Contenu |
|---|---|
| `database/` | `00` à `10` : base, tables, référentiels, fonctions, vues, triggers, procédures 5.1 et 5.2, IA, sécurité, génération des données ; `11` : tests unitaires ; `12` : scénarios de démonstration |
| `ia/` | configuration, accès aux données, architectures, 7 tâches (8 modèles), registre, tests unitaires, résultats |
| `dashboard/` | plateforme de supervision (Flask + Chart.js) |
| `docs/` | architecture, état de l'art, scénarios, guide de soutenance, dictionnaire de données (généré) |
| `presentation/` | présentation en anglais, répartition du travail entre les 9 membres (PDF) |
| `outils/` | génération de la documentation depuis le catalogue SQL Server |

## 6. Limites

- Les données sont simulées. Sur des mesures réelles, les erreurs seront plus grandes et les modèles devront être réentraînés.
  La surveillance de dérive (`ia.sp_SurveillerDerive`) est prévue pour cela.
- La turbidité au captage dépend surtout de la pluie à venir. Sans prévision météorologique en entrée, l'IA ne bat
  pas nettement la persistance sur ce paramètre à J+1 ; elle la bat sur l'ammonium et le COT.
- La station souterraine n'est pas optimisée par l'IA : ses doses n'ont presque pas varié dans l'historique,
  donc leur effet n'est pas apprenable. La règle y reste appliquée.
- Le point de référence amont reste exposé. Par temps sec, une anomalie à cet endroit ouvre un incident sans source
  connue (1 cas sur la période de test). C'est voulu : une pollution venant d'en dehors du bassin suivi doit être
  signalée.
- Le jumeau numérique est un modèle simplifié de la filière. Il sert de pilote virtuel pour l'évaluation et ne
  remplace pas des essais réels.

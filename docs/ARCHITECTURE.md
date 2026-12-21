# Architecture technique — SIGIE

## 1. Vue d'ensemble

SIGIE est organisé en trois couches. **La base de données est le cœur du système** : elle porte
les règles métier, la sécurité et les décisions. Python apporte l'apprentissage ; le tableau de bord
ne fait qu'afficher.

```mermaid
flowchart LR
    subgraph Terrain["Sources (simulées ici)"]
        M[Stations météo<br/>neige]
        B[Barrages<br/>nappes]
        R[Compteurs de secteurs<br/>télérelève]
        Q[Analyses<br/>laboratoire]
        F[Facturation]
    end
    subgraph SQL["SQL Server — base GestionEau"]
        T[(53 tables<br/>11 schémas)]
        TR[Triggers<br/>alertes automatiques]
        P[Procédures<br/>transactions, règles]
        O[Orchestrateur<br/>traitement quotidien]
        S[Sécurité<br/>rôles · RLS · masquage]
    end
    subgraph PY["Python — module ia/"]
        E[Export<br/>procédures ia.sp_Export_*]
        N[6 problèmes / 7 réseaux<br/>MLP · Transformer · LSTM · GRU<br/>comportement normal · autoencodeur]
        W[Registre + prévisions<br/>OPENJSON]
    end
    D[Tableau de bord<br/>Flask + Chart.js]

    Terrain --> P --> T
    T --> TR --> T
    T --> E --> N --> W --> T
    T --> O --> T
    T --> D
```

## 2. La boucle fermée IA → décision

L'IA n'est pas un rapport à part : ses sorties sont **réécrites dans la base** et déclenchent
automatiquement des décisions, sans intervention humaine.

```mermaid
sequenceDiagram
    participant SQL as SQL Server
    participant IA as Python (ia.main)
    participant Orch as pilotage.sp_TraitementQuotidien
    IA->>SQL: EXEC ia.sp_Export_* (jeux d'apprentissage)
    IA->>IA: entraînement + comparaison aux références
    IA->>SQL: ia.sp_EnregistrerEntrainement (métriques JSON)
    IA->>SQL: ia.sp_EnregistrerPrevisions (lot JSON)
    IA->>SQL: ia.sp_EnregistrerScoresAnomalie (lot JSON)
    IA->>Orch: lancement
    Orch->>SQL: contrôle qualité des données
    Orch->>SQL: alertes (sécheresse, autonomie, nappes, rendement)
    Orch->>SQL: rationnement par région
    Orch->>SQL: transferts inter-bassins (courbes de gestion)
    Orch->>SQL: dessalement J+1 (utilise la prévision du MLP)
    Orch->>SQL: fuites (écarts au comportement normal -> alertes + interventions)
    Orch->>SQL: risque sanitaire (classifieur -> alertes)
    Orch->>SQL: indicateurs (KPI)
    Orch->>SQL: contrôles de compteurs (scores de l'autoencodeur)
    Orch->>SQL: surveillance de la dérive des modèles
    Orch->>SQL: indicateurs avancés (ILI, SPI)
```

| Sortie de l'IA | Table | Consommée par | Décision produite |
|---|---|---|---|
| Consommation J+1 (MLP) | `ia.Prevision` | `pilotage.sp_PlanifierDessalement` | volume d'eau de mer à produire, coût |
| Apport J+1 (GRU/LSTM) | `ia.Prevision` | tableau de bord | anticipation des lâchers |
| Score d'anomalie (modèle de comportement normal) | `ia.Score_Anomalie` | `ia.sp_TraiterAnomalies` | alerte + intervention de recherche de fuite, priorisée |
| Risque de contamination | `ia.Prevision` | `ia.sp_TraiterRisqueQualite` | alerte + rechloration préventive avant le résultat du laboratoire (seuil appris, lu dans le registre) |
| Consommation J+1 à J+7, quantiles 10/50/90 (Transformer) | `ia.Prevision` (`CONSO_7J`) | `pilotage.sp_PlanHebdomadaireDessalement` | plan de dessalement de la semaine, médian ou prudent |
| Score de profil d'abonné (autoencodeur) | `ia.Score_Abonne` | `ia.sp_TraiterSuspectsCompteurs` | contrôles de compteurs priorisés par enjeu financier |
| Rétro-prévisions confrontées au réel | `ia.Prevision` | `ia.sp_SurveillerDerive` | alerte « dérive » : ré-entraînement recommandé |

## 3. Organisation de la base

| Schéma | Rôle | Exemples |
|---|---|---|
| `ref` | Référentiels | régions, calendrier (fériés, Ramadan), paramètres métier |
| `hydro` | Ressources | pluie, neige, barrages, nappes |
| `distrib` | Distribution | zones, secteurs, graphe hydraulique, abonnés, factures |
| `mer` | Eau de mer | stations et production de dessalement |
| `qualite` | Sanitaire | points de contrôle, normes, analyses |
| `assain` | Assainissement | stations d'épuration, réutilisation |
| `pilotage` | Décision | alertes, interventions, allocations, KPI, scénarios |
| `ia` | Intelligence artificielle | modèles, entraînements, prévisions, scores |
| `audit` | Traçabilité | journaux d'opérations, d'erreurs, DDL, exécutions |
| `secu` | Sécurité | prédicats Row-Level Security |
| `test` | Qualité logicielle | framework et tests unitaires |

Le dictionnaire de données complet et les diagrammes entité-association sont **générés depuis le
catalogue** : [DICTIONNAIRE_DONNEES.md](DICTIONNAIRE_DONNEES.md), [MODELE_DONNEES.md](MODELE_DONNEES.md),
[INVENTAIRE_OBJETS.md](INVENTAIRE_OBJETS.md).

## 4. Choix techniques et justification

| Besoin | Choix | Pourquoi |
|---|---|---|
| Seuils modifiables sans redéployer | `ref.Parametre` + `ref.fn_Param` | un ingénieur change un seuil d'alerte par un `UPDATE` |
| Historique des décisions de rationnement et des prix | **tables temporelles** | historisation automatique, requêtes `FOR SYSTEM_TIME` |
| Procédures appelables seules ou dans une transaction | `SAVE TRANSACTION` + `XACT_STATE()` | permet les tests unitaires isolés et la composition de procédures |
| Simulations « et si ? » sans polluer la base | simulation dans une transaction **annulée**, résultat en variable TABLE | les variables TABLE ne sont pas concernées par le `ROLLBACK` |
| Agrégats mensuels rapides | **vue indexée** `distrib.vw_ConsoMensuelle` | pré-agrégée et maintenue par le moteur |
| Analytique sur la facturation | **index columnstore** | compression et lecture par colonnes |
| Requêtes du tableau de bord sans bloquer les saisies | `READ_COMMITTED_SNAPSHOT` | les lectures ne posent pas de verrous partagés |
| Impact d'une panne | **CTE récursive** sur `distrib.Liaison_Hydraulique` | parcours d'un graphe de profondeur quelconque |
| Tendance d'une nappe | régression linéaire **en T-SQL** | calcul au plus près des données, sans export |
| Échanges en lot avec Python | **OPENJSON** + `MERGE` | un appel par lot au lieu d'un par ligne ; idempotent |
| Orchestration | table d'étapes + `sp_executesql` paramétré | ajouter ou désactiver une étape = une ligne de données |
| Données personnelles | **Dynamic Data Masking** + **Row-Level Security** | conformité (loi 09-08) : moindre privilège par région et par rôle |
| Traçabilité des changements de structure | trigger DDL + `EVENTDATA()` | qui a modifié quel objet, quand, avec quelle commande |
| Réseau hydraulique interrogé comme un graphe | **tables de graphe** + `SHORTEST_PATH` (procédures : SQL Server interdit les `MATCH` récursifs dans une fonction table) | comparaison directe avec la CTE récursive, testée |
| Diffusion des alertes | file « outbox » remplie par trigger, vidée avec `UPDLOCK, READPAST` | plusieurs envoyeurs en parallèle sans doublon ni blocage |
| Exploitation | Query Store, DMV, `DBCC CHECKDB`, sauvegarde `CHECKSUM` + `VERIFYONLY` | diagnostic de performance et sauvegardes vérifiées |
| Allocation au moindre coût | somme cumulée par fonction de fenêtre | ordre de mérite ensembliste, sans boucle |
| Tournées des équipes | heuristique de premier ajustement (rangement en boîtes) | une équipe ne dépasse jamais sa journée (testé) |
| Risque | Monte-Carlo : N simulations annulées + `PERCENTILE_CONT` | une probabilité au lieu d'un seul futur |

## 5. Modèle de sécurité

```mermaid
flowchart TB
    DN[role_direction_nationale<br/>u_directeur] --> DR[role_decideur_regional<br/>u_decideur_souss]
    DR -->|EXECUTE| PD[rationnement · dessalement · allocations · scénarios]
    OP[role_operateur<br/>u_operateur_casa] -->|EXECUTE uniquement| SA[procédures de saisie]
    AN[role_analyste<br/>u_analyste] -->|SELECT| V[schémas métier, données personnelles MASQUÉES]
    IA[role_service_ia<br/>u_service_ia] -->|EXECUTE / SELECT| SI[schéma ia]
    RLS{{Row-Level Security<br/>secu.pol_PerimetreRegional}} -.filtre par région.-> AL[pilotage.Alerte · Intervention · distrib.Abonne]
```

- Aucun rôle ne peut supprimer l'historique (`DENY DELETE` sur `hydro` et `qualite`), et un trigger
  `INSTEAD OF DELETE` protège en plus les mesures de barrages.
- Les opérateurs n'ont **aucun** accès direct aux tables : tout passe par des procédures qui valident.
- Le tableau de bord n'exécute que des requêtes **paramétrées** et écoute uniquement en local.

## 6. Modèle de transaction des procédures

```sql
DECLARE @tc INT = @@TRANCOUNT;
BEGIN TRY
    IF @tc = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION point_proc;
    ...                                   -- règles métier, THROW 5xxxx si violation
    IF @tc = 0 COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() = -1 OR (XACT_STATE() = 1 AND @tc = 0) ROLLBACK TRANSACTION;   -- tout annuler
    ELSE IF XACT_STATE() = 1 ROLLBACK TRANSACTION point_proc;                       -- annuler cette procédure seulement
    THROW;
END CATCH;
```

Codes d'erreur métier : `5001x` pluie, `5002x` consommation, `5003x` barrages, `5004x` allocations,
`5005x` tarifs, `5006x` graphe, `5007x` qualité, `5008x` interventions, `5010x` IA, `5011x` scénarios,
`5090x` assertions de test.

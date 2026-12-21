# SIGIE — Système Intégré de Gestion Intelligente de l'Eau

> Une plateforme de pilotage des ressources en eau d'une région, de la pluie jusqu'au robinet et au
> compteur : barrages, nappes, neige, réseau, eau de mer, eaux usées, irrigation. Elle unit une
> **base de données SQL Server avancée**, qui porte les règles métier, la sécurité, l'optimisation et
> les décisions, à **8 réseaux de neurones** qui anticipent, détectent et priorisent. Chaque choix est
> relié à l'état de l'art ([docs/ETAT_DE_L_ART.md](docs/ETAT_DE_L_ART.md)).

Projet académique : **Bases de données avancées (Transact-SQL)** et **Deep Learning** — version 2.3.
Les données sont **synthétiques** : les ouvrages portent des noms réels, mais toutes les valeurs sont simulées.

---

## 1. Les problèmes traités

| Domaine | Problème | Ce que fait SIGIE |
|---|---|---|
| **Pluie** | Sécheresses, orages | Indice SPI (OMM), alertes de crue, lâchers préventifs guidés par l'IA |
| **Barrages** | Remplissage bas, envasement | Autonomie, courbes de gestion, transferts entre bassins, projection de l'envasement, **risque Monte-Carlo** |
| **Montagne** | Neige, réserve invisible | Fonte suivie, intégrée à la prévision des apports |
| **Nappes** | Surexploitation | Tendance par régression en T-SQL, prélèvements plafonnés à la recharge |
| **Agriculture** | Le plus gros consommateur | Besoins des cultures **FAO-56**, sur- et sous-irrigation, potentiel du goutte-à-goutte |
| **Réseau** | 20 à 30 % de pertes | Bilan IWA, **ILI**, détection des fuites par IA, tournées des équipes |
| **Compteurs** | Compteurs bloqués, fraude | Autoencodeur sur 24 mois de factures, contrôles priorisés par enjeu |
| **Qualité** | Résultat du labo à 48 h | Conformité automatique, risque de contamination estimé par l'IA |
| **Eau de mer** | Coûteuse, énergivore | Plan de production sur la semaine (quantiles), énergie et CO₂ |
| **Coûts** | Quelle source mobiliser ? | **Mix au moindre coût** sous contraintes de durabilité |
| **Crise** | Décisions tardives | Traitement quotidien en 14 étapes, notifications ciblées, scénarios « et si ? » |
| **Exploitation** | Une base en production s'administre | Query Store, index, intégrité, sauvegardes vérifiées, optimisation mesurée |

## 2. Architecture

```mermaid
flowchart LR
    T[Mesures terrain<br/>pluie · neige · barrages · nappes<br/>secteurs · analyses · factures] --> DB
    subgraph DB[SQL Server — GestionEau]
        direction TB
        R[Règles métier<br/>triggers · procédures · transactions]
        O[Optimisation<br/>mix · transferts · tournées · Monte-Carlo]
        D[Décisions<br/>alertes · notifications · interventions]
        S[Sécurité et exploitation<br/>rôles · RLS · masquage · audit · Query Store]
    end
    DB -- exports --> IA[8 réseaux de neurones<br/>MLP · Transformer · LSTM/GRU/CNN<br/>comportement normal · autoencodeur · classifieur]
    IA -- prévisions, quantiles, scores (JSON) --> DB
    DB --> W[Tableau de bord web<br/>11 onglets · rapport imprimable]
```

Chaque nuit, le traitement quotidien (14 étapes, toutes journalisées) transforme les sorties de l'IA en
décisions. Il fixe le dessalement, ouvre les interventions de fuite et les contrôles de compteurs,
recommande les lâchers préventifs, planifie les tournées, surveille la dérive des modèles et envoie les
notifications.

## 3. En chiffres

| Base de données | | Intelligence artificielle et application | |
|---|---|---|---|
| Schémas | 11 | Réseaux de neurones | **8** (6 problèmes) |
| Tables (dont 2 de graphe) | 60 (+2 d'historique) | Méthodes de référence comparées | 9 |
| Procédures stockées | 51 | Validation croisée temporelle | oui (3 périodes) |
| Fonctions (scalaires, inline, multi-instructions) | 24 | Explicabilité, surveillance de dérive | oui |
| Vues (dont 1 indexée) | ≈ 20 | Tests unitaires Python | **19** |
| Triggers (9 DML + 1 DDL) | 10 | Tableau de bord | 11 onglets, 27 points d'API |
| Tests unitaires T-SQL | **47**, tous réussis | Scénarios de démonstration | **36**, sans erreur |
| Étapes du traitement quotidien | 14 | Déploiement complet | 1 commande, 6 à 11 min |
| Lignes générées (2 ans) | ≈ 121 000 | Code | ≈ 5 500 lignes T-SQL, 1 500 Python, 1 200 web |

## 4. Résultats de l'IA (dernier déploiement)

Les données de test ne sont jamais vues pendant l'apprentissage, et chaque réseau est comparé à une
méthode simple. Quand la méthode simple gagne, c'est écrit.

| Problème | Réseau | Résultat | Référence | Verdict |
|---|---|---|---|---|
| Consommation de demain | MLP 64-32 | **MAPE 3,41 %** ; validation croisée sur 3 périodes : 4,53 % ± 1,40 | Ridge 6,55 % (7,76 % en validation croisée) · naïve 9,30 % | ✅ meilleur sur **chacune** des 3 périodes |
| Consommation J+1 à J+7, probabiliste | **Transformer**, quantiles 10/50/90 | **MAPE 5,31 %**, couverture de l'intervalle 81,5 % (80 % visés) | Ridge 6,10 % | ✅ intervalles calibrés |
| Apport de demain par barrage | LSTM / GRU / CNN 1D, **apprentissage résiduel** | CNN 1D retenu sur la validation : **MAE 0,041 Mm³/j**, R² 0,95 | naïve 0,052 | ✅ pour le modèle retenu ; selon le tirage, LSTM ou GRU peuvent faire moins bien que la méthode naïve, d'où la sélection |
| Fuites par secteur (non supervisé) | Modèle de comportement normal, score lissé | **94 % des jours de fuite détectés**, F1 0,85, ROC-AUC 0,99 | règle « débit de nuit > 110 % » : 69 %, F1 0,75 | ✅ |
| Compteurs anormaux | Autoencodeur + k-means | **ROC-AUC 0,9999** : 110 contrôles trouvent 95 % des 115 anomalies ; type identifié à 96 % | règle annuelle : plafonne à 57 % | ✅ |
| Contamination avant le labo | MLP 32-16 | ROC-AUC 0,980 | régression logistique 0,982 ; règle chlore/turbidité | ⚖️ quasi-égalité ; l'IA **classe** les risques, la règle reste la référence |

**Rejeu opérationnel des fuites (120 jours, jour par jour).** Les 7 fuites apparues pendant la
période ont toutes été détectées en 0 à 2 jours. On compte 6 fausses alertes pour 9 secteurs.

**Surveillance de la dérive.** L'erreur récente du MLP (4,0 %) est légèrement au-dessus du 95e centile
historique (3,9 %), mais sous la marge de tolérance de 10 % : le modèle est « à surveiller », pas
« en dérive ».

**Ce qui a été corrigé en route** (détails dans [docs/GUIDE_SOUTENANCE.md](docs/GUIDE_SOUTENANCE.md)) :
- l'autoencodeur de fuites a été remplacé par un modèle de comportement normal ;
- l'apprentissage résiduel a été adopté pour les apports, après qu'un tirage a montré les réseaux battus par la méthode naïve ;
- le score de fuite est désormais lissé sur 2 jours ;
- le seuil sanitaire est fixé au F2 maximal ;
- la mesure des compteurs a été revue pour ne plus dépendre d'un seuil.

## 5. Démarrage rapide

**Prérequis** : Windows, SQL Server 2019 ou plus récent (testé sur SQL Server 2025 Express ; les tables
de graphe avec `SHORTEST_PATH` demandent 2019+), `sqlcmd`, Python **3.11** (TensorFlow n'existe pas pour
Python 3.14) et un pilote ODBC SQL Server 17 ou 18.

```powershell
py -3.11 -m pip install -r ia\requirements.txt      # une seule fois
.\deploy.ps1                                         # base + données + tests + IA + documentation
py -3.11 dashboard\app.py                            # puis http://127.0.0.1:5000  (rapport : /rapport)
```

| Commande | Effet |
|---|---|
| `.\deploy.ps1 -SansIA` | Base de données seule (environ 2 min) |
| `.\deploy.ps1 -AvecScenarios` | Joue aussi les 36 scénarios de démonstration |
| `py -3.11 -m ia.main --source csv` | IA **sans SQL Server** (instantané `ia/donnees_demo/`) |
| `EXEC test.sp_ExecuterTous;` | 47 tests unitaires T-SQL |
| `EXEC pilotage.sp_TraitementQuotidien;` | Traitement quotidien (14 étapes) |
| `EXEC pilotage.sp_MonteCarloSecheresse N'Test', 10, 180, 0.6, 1;` | Probabilité de passer sous le seuil critique |
| `EXEC audit.sp_RapportPerformance;` / `EXEC audit.sp_Sauvegarder;` | Diagnostic DBA / sauvegarde vérifiée |

⚠️ `deploy.ps1` **supprime puis recrée** la base `GestionEau`. `audit.sp_Sauvegarder` écrit un fichier
`.bak` dans le dossier de sauvegarde par défaut de l'instance.

## 6. Structure

```
├── deploy.ps1                         déploiement complet, journalisé dans logs/
├── database/                          14 scripts T-SQL, exécutés dans l'ordre
│   ├── 00 … 10                        base, tables, référentiels, fonctions, vues, triggers, procédures,
│   │                                  orchestration, simulation, sécurité, génération des données
│   ├── 11_modules_avances.sql         v2.1 SPI, IWA/ILI, transferts, compteurs, dérive · v2.2 FAO-56, mix,
│   │                                  crues, envasement, Monte-Carlo, tournées, carbone · v2.3 graphe,
│   │                                  notifications, outils DBA
│   ├── 12_tests_unitaires.sql         framework de tests et 47 tests
│   └── 13_scenarios_demo.sql          36 scénarios problème → solution
├── ia/                                TensorFlow / Keras 3 : 6 tâches, 8 réseaux, registre, explicabilité, 19 tests
├── dashboard/                         Flask + Chart.js (local, hors ligne) : 11 onglets, rapport imprimable
├── outils/generer_docs.py             documentation générée depuis le catalogue SQL
├── docs/                              architecture, état de l'art, scénarios, soutenance, dictionnaire, modèle
└── archive/v1/                        première version du projet
```

## 7. Notions couvertes

**Bases de données avancées** : schémas et moindre privilège · **tables temporelles** · **Dynamic Data
Masking** · **Row-Level Security** · index couvrants, **filtrés**, **columnstore** · **vue indexée** ·
fonctions scalaires, **inline**, multi-instructions · **CTE récursive** et **tables de graphe**
(`MATCH`, `SHORTEST_PATH`) · fonctions de fenêtre (`LAG`, `LEAD`, `RANK`, sommes cumulées,
`PERCENTILE_CONT`, `STDEV OVER`) · `GROUPING SETS` · `PIVOT` · `MERGE` + `OUTPUT` · **transactions
imbricables** (`SAVE TRANSACTION`, `XACT_STATE`) · verrous `UPDLOCK`, `HOLDLOCK`, **`READPAST`** (file
d'attente) · `TRY/CATCH/THROW` · triggers `AFTER`, `INSTEAD OF` et **DDL** · **JSON** · SQL dynamique
paramétré · **optimisation** : ordre de mérite, glouton, rangement en boîtes, Monte-Carlo ·
**trigonométrie FAO-56** et formule IWA en T-SQL · **Query Store**, DMV, `DBCC CHECKDB`, `BACKUP ...
CHECKSUM` · **optimisation mesurée** (fonction scalaire → inline : ×16) · tests unitaires automatisés.

**Deep Learning** : MLP (régression, classification) · **LSTM, GRU, CNN 1D** en concurrence ·
**apprentissage résiduel** · **Transformer** (attention multi-têtes, encodage de position appris) ·
**régression quantile** (perte pinball, quantiles monotones) · **autoencodeur** + **k-means** · modèle
de comportement normal (Huber, apprentissage robuste, lissage) · arrêt précoce · pondération des classes ·
seuil F2 · **explicabilité** par permutation · **validation croisée temporelle** · découpages sans fuite
d'information · registre de modèles · **surveillance de dérive** · mise en production dans la base.

## 8. Limites et perspectives

- **Données simulées** : il faut ré-entraîner et réévaluer sur des mesures réelles.
- Simplifications assumées et documentées : SPI en approximation normale (la loi gamma demande 30 ans
  d'historique), écart Tmax − Tmin paramétré pour Hargreaves, seuils ILI 4 et 8 propres au projet,
  coûts et facteur CO₂ indicatifs, liaisons de transfert hypothétiques.
- Perspectives : réseaux de neurones sur graphes pour localiser les fuites, apprentissage par
  renforcement pour les lâchers, optimisation pluriannuelle du mix (programmation linéaire), régression
  quantile conforme, données satellitaires d'enneigement.

## 9. Documentation

[Architecture](docs/ARCHITECTURE.md) · [État de l'art et sources](docs/ETAT_DE_L_ART.md) · [36 scénarios](docs/SCENARIOS.md) ·
[Guide de soutenance](docs/GUIDE_SOUTENANCE.md) · [Dictionnaire de données](docs/DICTIONNAIRE_DONNEES.md) ·
[Modèle de données](docs/MODELE_DONNEES.md) · [Inventaire des objets](docs/INVENTAIRE_OBJETS.md) ·
[Résultats de l'IA](ia/resultats/RESULTATS_IA.md)

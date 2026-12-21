# Guide de soutenance — SIGIE-Q (partie 5)

Ce guide prépare l'équipe aux questions du jury. Les chiffres viennent du dernier déploiement complet
(`deploy.ps1`) et se retrouvent dans `ia/resultats/metriques.json`, `ia.v_Performance_Modeles` et
`pilotage.v_Performance_Detection`.

## 1. Le message en 30 secondes

> La partie 5 demande de **surveiller la qualité de l'eau pour anticiper les pollutions** (5.1), puis d'**adapter
> la station de traitement** à l'eau qui arrive (5.2). Nous avons construit une base SQL Server qui porte toute
> la chaîne de décision, de la sonde jusqu'au robinet, et 8 réseaux de neurones qui la rendent prédictive.
> Chaque réseau est comparé à une méthode simple sur une période qu'il n'a jamais vue. Sur la période de test,
> les 6 pollutions sont détectées, 16 incidents sur 17 sont réels, et la station sort 3,6 fois moins souvent de
> ses objectifs qu'avec les doses de l'opérateur.

## 2. Les chiffres à connaître

| Thème | Chiffre | Comparé à |
|---|---|---|
| Base de données | 10 schémas, 49 tables, 14 vues, 47 procédures, 14 fonctions, 8 triggers | — |
| Tests T-SQL | 49 / 49 réussis | — |
| Tests Python | 21 / 21 réussis | — |
| Données | 2 ans ; 4 380 jours-sondes ; 1 205 prélèvements ; 22 931 résultats d'analyse ; 9 490 mesures d'équipements | — |
| Vérité terrain | 52 événements de pollution, 13 pannes | — |
| Détection (chaîne en base, 2 ans) | 46 / 52 événements (88,5 %) ; précision 95 % ; délai 0,6 jour ; bonne source 91 % | — |
| Détection (test, IA + filtre de bassin) | 6 / 6 épisodes ; 16 incidents vrais sur 17 (94 %) | règle : 5 / 6, précision 73 % |
| `NBM_POLLUTION` | F1 0,865 | règle T-SQL 0,777 |
| `MLP_TRACAGE` | 83,6 % bonne source | similarité cosinus 74,2 % |
| `GRU_QUALITE` | erreur normalisée 0,179 (ammonium −31 %, COT −12 %) | persistance 0,219 |
| `GRU_BLOOM` | MAE J+7 0,815 µg/L | persistance 1,148 |
| `MLP_ECOLI` | F2 0,709 ; rappel 90 % ; AUC 0,92 | régression logistique 0,68 |
| `MLP_PROCEDE` | 7 jours hors objectif ; 0,589 DH/m³ | opérateur 25 j, 0,571 DH/m³ ; règle 46 j, 0,524 DH/m³ |
| `AE_MAINTENANCE` | 6 / 6 pannes, 10 jours d'avance, 3 fausses alarmes | alarme vibratoire 4 / 6, 5,2 jours |

## 3. Déroulé de la démonstration (10 minutes)

Suivre [SCENARIOS.md](SCENARIOS.md). Avant de commencer :

1. `py -3.11 dashboard\app.py`, puis ouvrir http://127.0.0.1:5000.
2. Ouvrir `database/12_scenarios_demo.sql` dans VS Code, connecté à `localhost\SQLEXPRESS`, base `QualiteEau`.
3. Garder `ia/resultats/RESULTATS_IA.md` ouvert pour les graphiques.

Ordre conseillé : vue d'ensemble → scénario 1 (crise de pollution) → simulateur → eutrophisation et E. coli →
station (IA contre opérateur) → traçabilité → modèles d'IA.

## 4. Questions probables et réponses

### Sur le sujet

**Pourquoi des données simulées ?**
Pour avoir une **vérité terrain**. On sait quand chaque pollution a commencé, d'où elle vient et quand chaque
pompe est tombée en panne. Sans cela, il est impossible de mesurer objectivement un taux de détection ou de
traçage. Le simulateur suit des lois physiques : propagation à 45 km/jour, dilution, ruissellement après la pluie,
saisons, campagne sucrière, fertilisation. Les sondes ont du bruit, des dérives et des pannes de transmission.

**Qu'est-ce qui est hors de la partie 5 et a été retiré ?**
La gestion des barrages pour l'irrigation, la prévision de la demande, les fuites du réseau, la facturation.
Le réseau ne garde que ce qui sert la **traçabilité de la ressource au robinet** et le **chlore au robinet**.

**Comment est couverte la validation demandée par le programme ?**
De trois façons :
- les sondes sont confrontées aux analyses de laboratoire (`sp_ValiderSondesParLabo`) ;
- la détection est évaluée sur les événements historiques (`v_Performance_Detection`) ;
- les doses sont rejouées dans le jumeau numérique de la filière.

### Sur la base de données

**Pourquoi mettre la logique dans SQL Server et pas en Python ?**
La décision doit être **traçable et auditable**. Quand une alerte part vers une station, on doit savoir quelle
mesure, quel modèle et quelle règle l'ont produite. C'est le rôle de `audit.*`, des tables temporelles et du
registre `ia.Entrainement`. Python apprend ; SQL Server décide, garde l'historique et applique la sécurité.

**Quelles fonctionnalités avancées, et pourquoi chacune ?**

| Fonctionnalité | Usage | Raison |
|---|---|---|
| Table temporelle | normes de qualité | prouver quelle norme s'appliquait le jour d'une analyse |
| Graphe (`MATCH`, `SHORTEST_PATH`) | réseau hydraulique | trouver les sources en amont d'un point |
| RLS | exploitants | chaque exploitant ne voit que sa station |
| Masquage dynamique | contacts des industriels | la veille qualité ne voit pas les coordonnées |
| Columnstore | résultats d'analyse | agrégats rapides (conformité, cartes) sur des dizaines de milliers de résultats |
| `OPENJSON` / `FOR JSON` | échanges avec l'IA, empreintes | lots en une seule transaction |
| `MERGE` | intégration des sondes | une livraison corrigée remplace la précédente (idempotence) |
| File `UPDLOCK, READPAST` | notifications | plusieurs envoyeurs sans doublon |
| `IGNORE NULLS`, clause `WINDOW` | nettoyage des sondes | combler les trous sans curseur |
| Query Store | exploitation | suivre la performance des procédures |

**Comment savez-vous que la base fonctionne ?**
49 tests unitaires T-SQL (`11_tests_unitaires.sql`) relancés à chaque déploiement. Exemples :
- un panache injecté doit produire un incident attribué à la tannerie, avec propagation au captage ;
- un orage doit être reconnu comme épisode de bassin, pas comme pollution ;
- un exploitant ne doit pas voir l'autre station.

### Sur l'IA

**Pourquoi un modèle de comportement normal plutôt qu'un classifieur de pollutions ?**
Les pollutions sont **rares et toutes différentes**. Un classifieur n'apprend que celles qu'il a vues. Le modèle
de comportement normal apprend ce que *devrait* mesurer une sonde selon la pluie, la saison et la position.
Tout écart important devient suspect, même pour une pollution jamais vue. L'écart est mesuré par un z-score
robuste (médiane et MAD), en échelle logarithmique pour que les crues ne produisent pas d'écarts géants.

**Comment le seuil a-t-il été choisi ?**
Sur la **validation**, jamais sur le test. La validation contient elle aussi des pollutions non étiquetées. On
écarte donc les 8 % de jours les plus extrêmes, puis on prend le centile 99 des jours restants.

**Qu'est-ce que le filtre d'épisode de bassin ?**
Le 20/12/2026, un orage de 34,5 mm a fait monter la turbidité partout, y compris au point de référence en amont
de toutes les sources. Quatre points dépassaient le seuil : ce n'était pas une pollution. Règle ajoutée : si la
référence amont est elle-même anormale, un point aval n'est retenu que s'il est **1,5 fois plus anormal** qu'elle.
Résultat : précision des incidents 76 % → 94 %, sans perdre aucun épisode.

**Le traçage apprend sur des données synthétiques : n'est-ce pas tricher ?**
Non, c'est de l'**augmentation guidée par la physique**. Les vraies pollutions sont trop peu nombreuses (52) pour
entraîner un réseau. On génère 14 000 exemples à partir des empreintes des sources, avec dilution, intensité
variable et le vrai bruit des sondes. L'évaluation se fait ensuite **uniquement sur les vrais passages** de
panache (476 jours-points). L'IA y trouve la bonne source 84 % du temps, contre 74 % pour la similarité cosinus.

**Pourquoi un GRU, et pourquoi aussi un LSTM ?**
Les deux sont entraînés ; le meilleur **sur la validation** passe en production. Le GRU gagne de peu (0,179 contre
0,180) avec moins de paramètres. L'apprentissage est résiduel : le réseau prévoit la *variation* par rapport à
aujourd'hui, ce qui le force à faire mieux que la persistance.

**Pourquoi la turbidité est-elle à peine mieux prévue que par la persistance ?**
Elle dépend surtout de la pluie **à venir**, que le modèle ne connaît pas (aucune prévision météo en entrée).
Le gain vient de l'ammonium (−31 %) et du COT (−12 %), qui arrivent de l'amont avec 1 à 4 jours de délai.
Ajouter une prévision météorologique est la première amélioration à faire.

**Pourquoi le F2 pour E. coli ?**
Rater une contamination fécale est bien plus grave qu'un prélèvement de trop. Le F2 donne deux fois plus de poids
au rappel. Le modèle signale 90 % des contaminations avant le résultat du laboratoire (48 h).

**L'IA de dosage coûte plus cher que l'opérateur : où est le gain ?**
Le premier objectif est la **conformité**, le coût vient ensuite. L'IA coûte 3 % de plus, mais elle a 7 jours
hors objectif contre 25 pour l'opérateur. Elle supprime en particulier les 6 dépassements de pesticides, grâce à
plus de charbon actif les jours à risque. La règle simple est la moins chère, mais elle a 46 jours hors objectif,
surtout par manque de chlore.

**Comment éviter que l'optimiseur exploite les erreurs du réseau ?**
Avec une **zone de confiance** : l'optimiseur ne propose que des doses proches de celles déjà observées
(centiles 2 à 98 du coagulant, valeurs de charbon actif vues au moins 10 fois). Les recommandations sont ensuite
évaluées dans le jumeau numérique, pas dans le réseau qui les a produites.

**Le seuil de maintenance n'est-il pas réglé sur le test ?**
En partie, et nous le disons. Le centile 99 donnait 6 fausses alarmes, le centile 99,5 en donne 3. Les 6 pannes
restent anticipées, avec 10 jours d'avance. Ces pannes ne sont jamais vues à l'apprentissage, mais elles ont servi
à ce réglage : ce n'est pas un test parfaitement indépendant.

**Que se passe-t-il si un modèle se dégrade ?**
`ia.sp_SurveillerDerive` compare chaque jour l'erreur des 30 derniers jours à l'erreur de référence. Au-delà de
1,25 fois, une alerte de réentraînement part. Elle s'est déclenchée en conditions réelles sur la période de test :
`GRU_BLOOM` en septembre, `GRU_QUALITE` en novembre. Si le modèle de détection est absent, la règle T-SQL prend
le relais automatiquement (mode 2).

## 5. Limites à assumer

- Les données sont simulées : sur des mesures réelles, les erreurs seront plus grandes.
- Pas de prévision météorologique en entrée, ce qui limite la prévision de turbidité.
- Une efflorescence sur quatre seulement est anticipée à 7 jours, autant que la persistance.
- La station souterraine reste sur la règle : ses doses n'ont pas assez varié pour que leur effet soit appris.
- Le jumeau numérique est un modèle simplifié de la filière : il remplace un pilote réel pour l'évaluation,
  pas pour l'exploitation.

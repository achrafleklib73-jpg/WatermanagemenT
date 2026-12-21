# Guide de soutenance — SIGIE

## 1. Message central (à dire en 20 secondes)

> « Le Maroc gère une pénurie d'eau structurelle avec des décisions souvent prises trop tard.
> SIGIE place les **règles de décision dans la base de données**, où elles sont transactionnelles,
> sécurisées et testées, et confie aux **réseaux de neurones** ce que les règles ne savent pas faire :
> prévoir et détecter. Les deux se parlent chaque nuit, sans intervention humaine. »

## 2. Déroulé de la présentation (15 minutes)

| Min. | Diapositive | Contenu clé |
|---|---|---|
| 0-2 | Le problème | Barrages autour de 30 %, nappes qui s'enfoncent, 20 à 30 % de pertes, dessalement coûteux, décisions tardives |
| 2-4 | L'architecture | Schéma 3 couches et boucle fermée IA → décision ([ARCHITECTURE.md](ARCHITECTURE.md)) |
| 4-7 | La base de données | 11 schémas, modèle de données, 3 notions phares : transactions imbricables, tables temporelles, RLS + masquage |
| 7-10 | Le Deep Learning | 4 problèmes, 5 réseaux, tableau des résultats **avec les références** |
| 10-11 | Ce qui n'a pas marché | L'autoencodeur, et pourquoi le modèle de comportement normal le remplace (voir § 5) |
| 11-13 | Démonstration | Tableau de bord + 3 scénarios SSMS (§ 3) |
| 13-15 | Limites, perspectives | Données simulées, météo de J+1 supposée connue, passage en production |

## 3. Script de démonstration (8 à 10 minutes)

**Avant la séance** : `.\deploy.ps1`, puis `py -3.11 dashboard\app.py`. Ouvrir SSMS sur
`database\13_scenarios_demo.sql` et le navigateur sur http://127.0.0.1:5000.

1. **Vue d'ensemble** (1 min) : les 8 indicateurs, la courbe des barrages par rapport aux seuils, les alertes produites
   par les triggers, les procédures et l'IA.
2. **Réseau & fuites** (1 min) : le secteur au plus faible rendement, la perte en dirhams. L'indice d'anomalie montre
   les fuites comme des plateaux au-dessus de 1.
3. **SSMS, scénario 7** (1 min) : panne de la station de Casablanca, 4,3 millions d'habitants touchés, en une CTE récursive.
4. **SSMS, scénario 8** (1,5 min) : analyse « en attente du labo », puis le résultat positif arrive. L'alerte et
   l'intervention urgente apparaissent **sans aucune autre action** (trigger).
5. **SSMS, scénario 12** (1 min) : une allocation géante est refusée (`ROLLBACK`), l'eau potable est acceptée. Montrer
   que le refus figure **quand même** dans le journal.
6. **SSMS, scénario 15-16** (1 min) : `EXECUTE AS USER = 'u_analyste'` affiche les données masquées ; le décideur
   du Souss ne voit que sa région.
7. **Simulateur** (1,5 min) : 180 jours, 30 % de pluie, +2 °C, puis la même chose avec 20 % d'économies. Insister sur
   le fait que la base n'est jamais modifiée (transaction annulée).
8. **IA** (1 min) : registre des modèles, verdicts ✓ et ✕. Dans SSMS : `EXEC ia.sp_RejouerDetection 120;` montre
   chaque fuite réelle face à la première alerte de l'IA.
9. **Planification** (1,5 min) : éventail du Transformer (médiane + intervalle 10-90 %), puis le plan
   hebdomadaire **Q50 contre Q90** pour Casablanca : le prix de la sécurité en dirhams. Montrer le SPI
   et la proposition de transfert vers le barrage passé sous sa courbe de gestion.
10. **Abonnés & compteurs** (1 min) : compteurs à contrôler classés par enjeu ; « 100 contrôles
    trouvent 95 % des anomalies, la règle classique plafonne à 62 % ».
11. **Réseau, bilan IWA** (30 s) : l'ILI distingue un réseau mal entretenu d'un réseau simplement grand.
12. **Tests** (30 s) : `EXEC test.sp_ExecuterTous;` donne 33/33 en quelques secondes.

## 4. Questions probables du jury et réponses

**Bases de données**

- *Pourquoi tant de logique dans la base et pas dans l'application ?* — Les règles (plancher d'eau potable,
  rationnement, conformité sanitaire) doivent s'appliquer **quel que soit le client** (tableau de bord, Python,
  SSMS, futur ERP). Dans la base, elles sont transactionnelles, protégées par les droits et testées.
- *À quoi sert `SAVE TRANSACTION` ?* — Une procédure peut être appelée seule ou depuis une autre transaction
  (simulation, tests). En cas d'erreur métier, elle n'annule **que son propre travail** ; une transaction condamnée
  (`XACT_STATE() = -1`) est, elle, annulée entièrement. C'est ce qui permet de lancer les 26 tests dans des
  transactions annulées.
- *Pourquoi le journal du refus survit-il au ROLLBACK ?* — L'`INSERT` dans le journal est exécuté **après** le
  `ROLLBACK`, dans le bloc `CATCH`.
- *Pourquoi des tables temporelles plutôt qu'un trigger d'audit ?* — L'historique est garanti par le moteur,
  sans code à maintenir, et interrogeable directement (`FOR SYSTEM_TIME AS OF`, `ALL`).
- *Quelle est la limite de la vue indexée ?* — `SCHEMABINDING`, `COUNT_BIG(*)`, des fonctions déterministes et
  certaines options `SET` obligatoires. En échange, l'agrégat mensuel est maintenu par le moteur et lu sans calcul.
- *Pourquoi les curseurs, alors qu'on les déconseille ?* — Ils parcourent une poignée de régions et de barrages
  et appellent des fonctions par élément, ce qui reste lisible pour la soutenance. Tous les traitements de masse
  (simulation, facturation, alertes) sont ensemblistes.
- *Comment le scénario « et si ? » ne modifie-t-il pas la base ?* — Il simule l'avenir dans une transaction, copie
  le résultat dans une **variable TABLE** (non concernée par le `ROLLBACK`), annule la transaction, puis enregistre
  le résultat.
- *Le SQL dynamique de l'orchestrateur est-il injectable ?* — Non : les commandes sont des données internes
  administrées par le DBA, et la date est passée par `sp_executesql` **en paramètre**. L'API web n'exécute que des
  requêtes paramétrées.

**Modules issus de l'état de l'art**

- *Pourquoi un Transformer ?* — Une étude de 2024 sur 10 secteurs italiens rapporte environ 15 % d'erreur
  en moins par rapport aux LSTM. Ici, il bat Ridge sur les 7 horizons (5,52 % contre 6,12 %). Ce n'est pas
  un « effet de mode » : il est comparé à deux références.
- *À quoi servent les quantiles ?* — À **décider**. Le dessalement se planifie sur la médiane (Q50) ou de
  façon prudente (Q90). La couverture mesurée de l'intervalle 10-90 % est de 79,8 % pour 80 % visés : les
  intervalles sont calibrés. Une couche du réseau garantit q10 ≤ q50 ≤ q90.
- *Votre SPI est-il le vrai SPI ?* — Non, et c'est écrit : l'OMM ajuste une loi gamma sur 30 ans. Faute de
  cet historique, nous utilisons une approximation normale, paramétrable. Les catégories sont celles de l'OMM.
- *L'ILI n'est-il pas critiqué ?* — Si : la formule UARL vient de réseaux bien entretenus et dépend de la
  qualité des données d'entrée. C'est pourquoi il est affiché avec le rendement et les pertes par
  branchement, et seuls 1 et 1,5 sont présentés comme des références normatives.
- *Pourquoi un autoencodeur pour les compteurs, alors qu'il a échoué pour les fuites ?* — Parce que la
  **structure du signal** est différente. Une anomalie de compteur casse la **forme** d'un profil saisonnier
  de 24 mois, que le goulot ne sait pas reconstruire. Une fuite de réseau est un décalage cohérent, facile
  à reconstruire. Même outil, conclusion inverse : c'est l'analyse du signal qui décide.
- *Comment savez-vous que les modèles restent bons ?* — Les prévisions sont confrontées au réel chaque
  jour (`ia.vw_DeriveModeles`). Au-delà de 1,5 fois l'erreur de test, une alerte « dérive » demande un
  ré-entraînement.

**Versions 2.2 et 2.3**

- *Comment calculez-vous les besoins des cultures ?* — Avec la méthode FAO-56 : rayonnement extraterrestre
  (validé sur l'exemple 8 de la FAO, Ra = 32,2 MJ/m²/j), ET0 de Hargreaves, coefficients culturaux,
  pluie efficace, efficience du réseau. Limite assumée : l'écart Tmax − Tmin est paramétré, car seule la
  température moyenne est simulée.
- *Le goutte-à-goutte fait-il vraiment économiser de l'eau ?* — Les projets mesurent 25 à 35 % d'économie,
  mais des chercheurs (Molle) montrent que l'eau « économisée » sert souvent à étendre les surfaces. SIGIE
  affiche donc un **potentiel**, pas une économie garantie.
- *Pourquoi le mix « optimal » coûte-t-il plus cher que le mix réel ?* — Parce qu'il respecte la durabilité :
  le mix réel est moins cher car il puise dans la nappe plus que sa recharge. C'est le coût caché de la
  surexploitation, rendu visible.
- *Comment l'allocation est-elle calculée sans boucle ?* — Sources triées par coût ; la somme cumulée des
  capacités (`SUM() OVER (ORDER BY coût)`) donne directement ce que chaque source fournit. L'eau potable est
  servie d'abord, l'irrigation ensuite avec ce qui reste.
- *Pourquoi un Monte-Carlo ?* — Une simulation donne un futur ; dix simulations à météo aléatoire donnent une
  **probabilité**. Chaque tirage tourne dans une transaction annulée : la base n'est jamais modifiée.
- *Pourquoi des tables de graphe en plus de la CTE récursive ?* — Pour comparer deux technologies sur le même
  problème. Un test vérifie qu'elles trouvent les mêmes ouvrages. Découverte en cours de route : SQL Server
  interdit les `MATCH` récursifs dans une fonction table, d'où des procédures.
- *Comment garantissez-vous qu'une notification n'est pas envoyée deux fois ?* — La file est lue avec
  `UPDLOCK, READPAST` : un second envoyeur saute les lignes déjà verrouillées au lieu de les attendre ou de les
  dupliquer. C'est le patron « outbox ».
- *Les apports des barrages : le réseau battait-il vraiment la méthode naïve ?* — Pas toujours : sur un tirage
  de données, les trois réseaux faisaient moins bien que « demain = aujourd'hui ». Correction : **apprentissage
  résiduel**. Le réseau prédit la variation depuis la veille, donc il part de la méthode naïve et apprend
  seulement la correction. L'erreur a été divisée par deux.
- *Votre score de test n'est-il pas de la chance ?* — La consommation est évaluée par **validation croisée
  temporelle** (3 périodes successives) : le MLP bat Ridge sur chacune.

**Deep Learning**

- *Comment évitez-vous la fuite d'information ?* — Découpage **chronologique** (on apprend sur le passé et on teste sur
  les mois les plus récents) ; normalisation, référence par secteur et seuils calculés **sur l'apprentissage
  uniquement** ; choix GRU/LSTM sur la validation, jamais sur le test.
- *GRU ou LSTM ?* — Les deux sont entraînés et le meilleur sur la **validation** (jamais sur le test) est retenu ; selon le tirage des données, c'est l'un ou l'autre. Le GRU a moins de paramètres, ce qui l'avantage souvent sur 2 ans de données. Le choix est refait à chaque entraînement.
- *Pourquoi vos modèles sont-ils comparés à des méthodes simples ?* — Un réseau qui ne bat pas « demain = aujourd'hui »
  n'a aucune valeur. Les références sont une méthode naïve, une méthode saisonnière, la régression Ridge, la régression
  logistique et les règles métier.
- *La régression logistique bat votre réseau sur la qualité : pourquoi le garder ?* — Dans la simulation, le risque
  est généré par une formule **logistique**, la régression logistique est donc le modèle exact. C'est une leçon :
  le Deep Learning n'est pas toujours nécessaire. Sur des données réelles, aux interactions non linéaires, le
  réseau peut prendre l'avantage ; l'architecture permet de basculer sans toucher à la base.
- *Le seuil de décision du classifieur ?* — Il maximise le F2 sur la validation (rater une contamination coûte
  4 fois plus qu'une fausse alerte). Il est enregistré dans le registre (JSON) et **lu par SQL** :
  `ia.sp_TraiterRisqueQualite`.
- *Que vaut la détection de fuites en conditions réelles d'exploitation ?* — `ia.sp_RejouerDetection` rejoue
  120 jours, jour par jour, avec clôture des interventions par le terrain. Au dernier déploiement, les 5 fuites détectables ont été détectées (délai de 1 à 14 jours, le plus long pour une petite fuite de 42 m³/h) ; la 6e a commencé le dernier jour. On compte 5 fausses alertes pour 9 secteurs.
- *Et avec des données réelles ?* — Les erreurs seront plus grandes. Il faudrait des données de capteurs plus
  riches (débits horaires) et un suivi de la dérive des modèles.

## 5. L'histoire de l'autoencodeur (à raconter : le jury apprécie)

1. Première idée : un **autoencodeur** sur 7 jours de débit de nuit, rendement et pression. Une fuite devait se
   reconstruire mal. Résultat : **F1 0,33**, contre 0,91 pour une simple règle de seuil.
2. Diagnostic n° 1 : la simulation était trop « propre » (aucun usage nocturne légitime). Ajout de la chaleur
   (arrosage, climatisation) et du Ramadan (shour), qui piègent la règle fixe.
3. Diagnostic n° 2 : une normalisation **globale** noyait l'écart dû à une fuite (quelques %) dans les écarts entre
   secteurs (70 à 80 % de rendement). Correction : normalisation par secteur. L'analyse séparée montrait alors que
   le rendement seul atteignait une ROC-AUC de 0,98.
4. Diagnostic n° 3, la vraie cause : une fuite est un décalage **cohérent et persistant**, que le goulot de
   l'autoencodeur reconstruit **facilement**, alors que le bruit normal ne se reconstruit pas. L'erreur de
   reconstruction signalait donc le bruit (ROC-AUC 0,57).
5. Solution : un **modèle de comportement normal**, où le réseau prédit les grandeurs surveillées à partir du contexte
   (chaleur, Ramadan, demande facturée) sans pouvoir les recopier, et un score unilatéral dans le sens d'une fuite.
   Résultat : **98 % des jours de fuite détectés**, ROC-AUC 0,996.

**Leçon** : choisir une architecture d'après la **structure du signal**, et le vérifier par une analyse
exploratoire avant d'ajuster des hyperparamètres.

## 6. Chiffres à connaître (version 2.3, dernier déploiement)

| | |
|---|---|
| Base | 11 schémas, 60 tables (dont 2 de graphe), 51 procédures, 24 fonctions, 20 vues, 10 triggers, 5 rôles |
| Qualité logicielle | 47 tests T-SQL et 19 tests Python, tous réussis ; 36 scénarios joués sans erreur ; déploiement en une commande |
| Exploitation | traitement quotidien en 14 étapes ; Query Store ; sauvegarde vérifiée ; optimisation mesurée ×16 (facturation) |
| Consommation J+1 (MLP) | MAPE 3,41 % (Ridge 6,55 %, naïve 9,30 %) ; validation croisée 4,53 % ± 1,40 contre 7,76 % ; meilleur sur les 3 périodes |
| Consommation J+1 à J+7 (Transformer) | MAPE 5,31 % (Ridge 6,10 %) ; couverture 10-90 % : 81,5 % pour 80 % visés |
| Apports (apprentissage résiduel) | CNN 1D retenu sur la validation : MAE 0,041 contre 0,052 (naïve), R² 0,95 ; LSTM et GRU moins bons sur ce tirage, d'où la sélection automatique |
| Fuites | 94 % des jours de fuite détectés (règle : 69 %), F1 0,85 contre 0,75 ; rejeu : 7 fuites sur 7 en 0 à 2 jours, 6 fausses alertes en 120 jours |
| Compteurs | ROC-AUC 0,9999 ; 110 contrôles trouvent 95 % des 115 anomalies ; la règle annuelle plafonne à 57 % |
| Qualité | ROC-AUC 0,980 contre 0,982 (logistique) : quasi-égalité, la règle métier reste la référence opérationnelle |
| Agriculture | Doukkala sur-irriguée, Tadla sous-irriguée ; potentiel goutte-à-goutte de l'ordre de 150 Mm³/an (simulation) |
| Risque | Monte-Carlo : Youssef Ben Tachfine passe sous son seuil critique dans 100 % des tirages (6 mois, 60 % de pluie, +1 °C) |

**Dérive : « à surveiller » plutôt qu'« en dérive ».** La première version comparait l'erreur récente à la
moyenne du test et déclenchait une alerte en novembre, simplement parce que la saison des pluies est plus
difficile. Elle compare maintenant l'erreur des 14 derniers jours au **95e centile des erreurs glissantes
passées**, avec une marge de tolérance de 10 % (hystérésis) : l'alerte ne part que si le modèle se dégrade vraiment.
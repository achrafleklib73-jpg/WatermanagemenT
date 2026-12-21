# Catalogue des scénarios — problème → solution

Fichier : [`database/13_scenarios_demo.sql`](../database/13_scenarios_demo.sql) — 36 scénarios. Dans SSMS, sélectionner un
bloc puis **F5**. Chaque scénario montre un **problème réel** de la gestion de l'eau au Maroc et la
**notion de base de données avancée** qui le résout.

| # | Problème | Solution | Notions T-SQL / IA démontrées |
|---|---|---|---|
| 1 | Pluies irrégulières : sécheresse installée, orages violents | Indice de sécheresse par région ; un orage de 86 mm déclenche une alerte crue critique | fonction scalaire, `MERGE`, trigger `AFTER INSERT`, seuils dans `ref.Parametre` |
| 2 | « Combien de temps l'eau va-t-elle durer ? » | Autonomie sans pluie + projection jour par jour sur un an | fonction table **multi-instructions**, boucle `WHILE` |
| 3 | La neige est une réserve invisible | Apport de la fonte calculé par montagne et par mois | `CROSS APPLY` sur fonction, agrégation |
| 4 | Les nappes s'épuisent en silence | Tendance en m/an et années restantes avant le seuil critique | **régression linéaire en T-SQL** (moindres carrés) |
| 5 | Fuite massive ou gaspillage | Alerte de surconsommation automatique ; double saisie refusée | trigger, `THROW` avec code métier |
| 6 | 25 à 30 % de l'eau se perd dans les réseaux | Rendement, eau non facturée, perte en dirhams par secteur | vue d'analyse, `CROSS JOIN` de bornes, paramètres de valorisation |
| 7 | Panne de la station de traitement de Casablanca : qui est privé d'eau ? | 4 secteurs, 4,3 millions d'habitants, sources de secours identifiées | **CTE récursive** sur un graphe |
| 8 | Contamination après un orage ; le labo répond en 48 h | Analyse « en attente », puis résultat positif → alerte + intervention urgente automatique | trigger `AFTER INSERT, UPDATE`, `OUTPUT INTO`, `STRING_AGG` |
| 9 | D'où vient l'eau aujourd'hui ? | Bilan barrages / eau de mer / nappes par région | fonction table **inline**, `OUTER APPLY` |
| 10 | Crise : sécheresse + barrage critique | Détection automatique puis rationnement par usage ; historique des quotas | **curseurs**, `UPDATE ... OUTPUT`, **table temporelle** `FOR SYSTEM_TIME ALL` |
| 11 | Les barrages ne suffisent plus | Volume à dessaler demain et coût, à partir de la prévision du réseau de neurones | paramètres `OUTPUT`, transaction, lien avec l'IA |
| 12 | Une demande d'eau peut vider un barrage critique | Refus avec `ROLLBACK` ; l'eau potable reste prioritaire ; le refus est tout de même journalisé | transaction, `UPDLOCK, HOLDLOCK`, `TRY/CATCH`, journal écrit après le rollback |
| 13 | « Et si la sécheresse s'aggravait de 70 % avec +2 °C ? » | Simulation de 6 mois, avec et sans 20 % d'économies d'eau ; la base n'est pas modifiée | **simulation dans une transaction annulée**, variables TABLE, JSON |
| 14 | Inciter à économiser l'eau | Tarification progressive ; changement de prix tracé automatiquement | fonction de calcul par tranches, table temporelle |
| 15 | Protection des données personnelles des abonnés | Un analyste voit `xxxx` à la place du CIN, du téléphone et de l'e-mail | **Dynamic Data Masking**, `EXECUTE AS USER` |
| 16 | Chaque direction régionale ne doit voir que sa région | Le décideur du Souss ne voit que les alertes du Souss ; un opérateur ne peut rien supprimer | **Row-Level Security**, `DENY` |
| 17 | Capteurs muets, valeurs aberrantes | Trous dans les séries et z-scores > 4 | **gaps and islands** (`LEAD`), `STDEV OVER` |
| 18 | Les décisions arrivent trop tard | Traitement quotidien automatique en 7 étapes, chaque étape journalisée | orchestrateur piloté par une table, `sp_executesql` paramétré |
| 19 | Rendre compte | Rapport mensuel en 8 tableaux + export JSON pour le web | `FIRST_VALUE`, `RANK`, `DENSE_RANK`, **vue indexée**, `PIVOT`, `FOR JSON` |
| 20 | L'IA est-elle utile ? | Registre des modèles, prévisions comparées au réel, fuites et risques transformés en interventions | `JSON_VALUE`, boucle fermée IA → décision |
| 21 | « Il pleut moins » n'est pas une mesure | Indice SPI à 1 et 3 mois, catégories OMM | fonction scalaire, vue, calendrier x normales |
| 22 | 75 % de rendement : réseau mal entretenu ou simplement grand ? | Bilan d'eau IWA et indice ILI = pertes réelles / pertes inévitables | formule IWA en T-SQL, vue d'analyse, seuils paramétrables |
| 23 | Un barrage sous son niveau de sécurité pendant qu'un autre déborde | Courbes de gestion et optimisation des transferts inter-bassins | algorithme glouton (curseur), transaction, `SAVE TRANSACTION`, alertes |
| 24 | Produire juste ce qu'il faut d'eau de mer pour la semaine | Plan sur 7 jours à partir des quantiles du Transformer (médian ou prudent) | paramètres `OUTPUT`, procédure réutilisée en boucle, prévision probabiliste |
| 25 | Compteurs bloqués, fraudes, fuites chez l'abonné | Autoencodeur sur 24 mois de factures, contrôles priorisés par enjeu | import `OPENJSON`, `RANK()`, interventions automatiques |
| 26 | Un modèle se dégrade en production | Surveillance de la dérive : erreur récente face à l'erreur de test, importance des variables | `JSON_VALUE` / `JSON_QUERY`, vue MLOps, alerte automatique |
| 27 | L'irrigation consomme l'essentiel de l'eau, sans référence objective | Besoins des cultures FAO-56 (Hargreaves, Kc), sur- et sous-irrigation, économie du goutte-à-goutte | trigonométrie en T-SQL (validée sur l'exemple 8 de la FAO), fonction table inline, CTE |
| 28 | Quel mix d'approvisionnement est le moins cher, et durable ? | Ordre de mérite à deux niveaux (eau potable puis irrigation) sous contraintes de durabilité | **somme cumulée par fonction de fenêtre** (allocation ensembliste), UNION ALL, variable TABLE |
| 29 | Une crue arrive sur un barrage presque plein | Lâcher préventif calculé sur la borne haute (quantile 90 %) de la prévision IA | lien IA → décision, démonstration dans une transaction annulée |
| 30 | Les barrages perdent de la capacité chaque année | Envasement : capacité perdue, projection à 20 ans, années avant la moitié de la capacité | POWER, LOG, intérêts composés en T-SQL |
| 31 | Une seule simulation ne dit pas le risque | **Monte-Carlo** : probabilité de passer sous le seuil critique, percentiles du remplissage final | boucle de transactions annulées, PERCENTILE_CONT |
| 32 | Trop d'interventions pour trop peu d'équipes ; coût climatique de l'eau | Tournées par premier ajustement (priorité sanitaire, valeur par heure) ; énergie et CO₂ par filière | heuristique de rangement en boîtes, vue d'empreinte carbone |
| 33 | D'où vient l'eau de chaque secteur ? | Mêmes questions que le scénario 7, en langage de graphe | **tables de graphe** `AS NODE` / `AS EDGE`, `MATCH`, `SHORTEST_PATH`, `STRING_AGG ... WITHIN GROUP (GRAPH PATH)` |
| 34 | Une alerte que personne ne reçoit ne sert à rien | Abonnements par région, catégorie et niveau ; file de notifications remplie par trigger et vidée par lots | file d'attente « outbox », `UPDLOCK, READPAST, ROWLOCK`, `UPDATE TOP ... OUTPUT`, index filtré |
| 35 | Exploiter la base comme en production | Query Store, index inutiles et manquants, requêtes coûteuses, `DBCC CHECKDB`, sauvegarde vérifiée | DMV, Query Store, `BACKUP ... WITH CHECKSUM`, `RESTORE VERIFYONLY` |
| 36 | La facturation est lente | Le Query Store désigne la fonction scalaire appelée 65 000 fois ; réécriture en fonction table inline, montants identiques (test), calcul **16 fois plus rapide** | Query Store, fonction table inline, `CROSS APPLY`, mesure avant/après |

## Tests automatisés

`EXEC test.sp_ExecuterTous;` lance les 47 tests unitaires T-SQL. Chacun tourne dans une transaction
annulée, donc les tests ne modifient jamais la base. Ils couvrent :

- **Fonctions** : facturation progressive (105,07 DH pour 15 m³), non-conformités, régression (pente
  exacte de 1,000 m/an sur une nappe fictive), graphe hydraulique, projection.
- **Transactions** : bilan hydrique exact, refus avec rollback et journalisation conservée, déversement,
  rationnement, dessalement borné par la capacité, refus d'un scénario dans une transaction ouverte.
- **Triggers** : crue, surconsommation, protection de l'historique, contamination → intervention,
  cycle de vie des interventions.
- **Sécurité** : Row-Level Security et masquage des données.
- **Intégration** : import JSON des prévisions, orchestrateur complet (7 étapes réussies).

Côté Python : `py -3.11 -m unittest discover -s ia\tests -t .` (19 tests : variables, découpages, quantiles monotones, perte pinball, calendrier, interprétation des profils, explicabilité, sérialisation JSON).
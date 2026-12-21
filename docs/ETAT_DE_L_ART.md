# État de l'art et justification des choix — Partie 5

Ce document relie chaque élément de la partie 5 à une pratique reconnue (norme, méthode de référence, publication)
et explique pourquoi elle a été retenue.

## 1. Surveillance multiparamétrique de la ressource (5.1)

| Besoin | Pratique reconnue | Mise en œuvre dans SIGIE-Q |
|---|---|---|
| Classer la qualité d'un point sur une période | **Indice de qualité de l'eau du CCME** (Conseil canadien des ministres de l'environnement, 2001) : combinaison de F1 (étendue), F2 (fréquence) et F3 (amplitude des dépassements) | `mesure.fn_IndiceCCME`, `mesure.sp_RapportQualitePoint` |
| Grille de classes par paramètre | Grilles à 5 classes de qualité des eaux de surface (principe des grilles SEQ-Eau, de la norme marocaine NM 03.7.001 et des grilles de l'agence de bassin) | `ref.Grille_Qualite`, `mesure.fn_ClasseQualite` |
| Normes de l'eau potable | **OMS, Directives de qualité pour l'eau de boisson** (4ᵉ éd., 2022) ; **directive (UE) 2020/2184** (pesticides 0,1 µg/L par substance, PFAS) ; **NM 03.7.001** | `ref.Norme`, table **temporelle**, qui garde l'historique des révisions (ex. PFAS) |
| État trophique d'une retenue | **Classification OCDE** de l'eutrophisation (Vollenweider et Kerekes, OCDE, 1982) : oligo-, méso-, eu- et hypereutrophe selon la chlorophylle a | `terrain.sp_EtatTrophique` ; seuil d'efflorescence 25 µg/L |
| Cyanobactéries | Les sondes de **phycocyanine** sont utilisées comme indicateur précoce des cyanobactéries ; microcystine-LR mesurée au laboratoire (valeur guide OMS 1 µg/L) | Paramètres `PHYCO`, `CYANO`, `MCLR` |
| Données de sonde imparfaites | Contrôle qualité automatique des capteurs : plages plausibles, valeurs figées, trous de transmission, confrontation au laboratoire | Trigger `trg_Sonde_Plausibilite`, vue `v_Sonde_Nettoyee` (IGNORE NULLS), `sp_ValiderSondesParLabo` |
| Pluie antécédente | **Indice de précipitations antécédentes** (Kohler et Linsley, 1951) | Variables `api_rapide` et `api_lent` des modèles |

## 2. Détection, traçage et propagation des pollutions (5.1)

| Besoin | Pratique reconnue | Mise en œuvre |
|---|---|---|
| Détecter un rejet sans exemples étiquetés | **Modèle de comportement normal** : un réseau apprend la réponse normale d'un système à son contexte, et l'écart inexpliqué signale l'anomalie. La méthode est très utilisée en surveillance d'équipements (par ex. Schlechtingen et Santos, *Mechanical Systems and Signal Processing*, 2011) | `NBM_POLLUTION` (MLP 48-24) |
| Écart robuste | Médiane et **écart absolu médian** (MAD × 1,4826), insensibles aux valeurs extrêmes (Hampel ; Rousseeuw et Croux, 1993) | Score d'écart réduit par point et par paramètre, calculé dans l'espace log où le bruit est homogène |
| Pluie ≠ pollution | Les crues augmentent turbidité et COT partout : un détecteur naïf confond ruissellement et rejet | Règle T-SQL : turbidité et COT neutralisés par temps de pluie ; modèle IA : la pluie est une entrée du modèle |
| Identifier la source | **Empreinte chimique** des rejets (signature) comparée à l'écart observé, restreinte aux sources en amont | `terrain.fn_TracerParEmpreinte` (cosinus, T-SQL) et `MLP_TRACAGE` |
| Peu d'épisodes réels pour apprendre | **Science des données guidée par la théorie** (Karpatne et al., *IEEE TKDE*, 2017) : on génère des exemples à partir des lois physiques connues (atténuation, dilution) et on évalue sur les cas réels | 14 000 empreintes synthétiques ; évaluation sur 476 jours de passage réels |
| Prévoir l'arrivée au captage | Transport advectif à vitesse moyenne, décroissance exponentielle avec la distance, dilution dans la retenue | `terrain.fn_PropagationDepuis`, `fn_Attenuation`, `pilotage.Prevision_Propagation` |
| Modéliser le bassin | Réseau hydrographique = **graphe orienté** | Tables de graphe `terrain.Noeud` / `Ecoulement`, `MATCH` et `SHORTEST_PATH` |

## 3. Prévision de la qualité, des efflorescences et du risque microbiologique (5.1)

| Besoin | Pratique reconnue | Mise en œuvre |
|---|---|---|
| Séries temporelles multivariées | Réseaux récurrents **LSTM** (Hochreiter et Schmidhuber, 1997) et **GRU** (Cho et al., 2014) | `GRU_QUALITE` et `LSTM_QUALITE` mis en concurrence, choix sur la validation |
| Référence honnête | En prévision, la **persistance** (demain = aujourd'hui) est la référence minimale ; un modèle utile doit la battre | Persistance + régression ridge pour chaque prévision |
| Séries très autocorrélées | **Apprentissage résiduel** : prévoir la variation plutôt que le niveau | Appliqué à la qualité au captage et à la chlorophylle |
| Efflorescences | La chlorophylle suit la température de l'eau, l'ensoleillement et les nutriments avec 1 à 2 semaines de décalage | `GRU_BLOOM`, fenêtre de 21 jours, horizon 7 jours |
| Risque fécal avant le laboratoire | Modèles de **nowcasting** de la qualité bactériologique à partir de la turbidité et de la pluie (ex. logiciel *Virtual Beach* de l'US EPA) | `MLP_ECOLI` comparé à la régression logistique |
| Coût asymétrique des erreurs | Score **F-bêta** (van Rijsbergen, 1979), β = 2 : manquer une contamination coûte plus qu'un prélèvement de trop | Seuil F2 choisi sur la validation |
| Explicabilité | **Importance par permutation** (Breiman, 2001) | Stations amont qui comptent pour le captage ; indicateurs du risque E. coli |

## 4. Optimisation de la production d'eau potable (5.2)

| Besoin | Pratique reconnue | Mise en œuvre |
|---|---|---|
| Filière de surface | Coagulation-floculation, décantation, filtration sur sable, **charbon actif en poudre** (pesticides, goût et odeur, cyanotoxines), désinfection au chlore | Station `ST-OER` (10 étapes), jumeau `traitement.fn_ModeleProcede` |
| Filière souterraine | Dénitratation sur résine échangeuse d'ions et chloration | Station `ST-NAP` |
| Dose de coagulant | Remplacer l'essai en jar test quotidien par un modèle de procédé : sujet très étudié en traitement de l'eau | `MLP_PROCEDE` (modèle de substitution) + optimiseur sous contraintes |
| Sous-produits de chloration | Les **THM** croissent avec le carbone organique, la dose de chlore et la température (modèles empiriques de type Amy et al., *JAWWA*, 1987) | Contrainte THM < 80 µg/L avec marge de 70 |
| Rester dans le domaine connu | **Zone de confiance** : un modèle appris sur des données ne doit pas extrapoler | L'optimiseur n'explore que les doses déjà pratiquées (essais compris) |
| Humain dans la boucle | La recommandation est proposée ; l'opérateur décide | `sp_DeciderRecommandation` (APPLIQUEE / REJETEE) |
| Maintenance prédictive | **Autoencodeurs** pour la détection d'anomalies (Sakurada et Yairi, 2014) ; sévérité vibratoire **ISO 10816 / ISO 20816** | `AE_MAINTENANCE` comparé à l'alarme vibratoire |
| Traçabilité ressource → robinet | Plans de gestion de la sécurité sanitaire de l'eau (**Water Safety Plans**, OMS) : maîtrise des risques du bassin au robinet | `reseau.sp_TracerEau`, lots de production, analyses au robinet |

## 5. Base de données avancée

| Fonction | Choix | Pourquoi |
|---|---|---|
| Historique des normes | Table temporelle `ref.Norme` | Une analyse ancienne est jugée avec la norme en vigueur à sa date (`FOR SYSTEM_TIME AS OF`) |
| Données sensibles | Dynamic Data Masking (contacts des pollueurs) | Seul le superviseur voit les coordonnées |
| Cloisonnement des stations | Row-Level Security | Un exploitant ne voit que sa station |
| Volume des mesures | Index columnstore, index filtrés, vue indexée | Agrégats rapides pour la plateforme |
| Qualité des données | Triggers de conformité et de plausibilité, protection des résultats validés | Les règles sont garanties par la base, quelle que soit l'application |
| Échanges avec l'IA | JSON (`OPENJSON`, `FOR JSON`), procédures d'export / import | Contrat stable, lots de 500 lignes, aucune requête construite par concaténation |
| Exploitation | Query Store, journal DDL, file de notifications `UPDLOCK, READPAST` | Base administrable et concurrente |

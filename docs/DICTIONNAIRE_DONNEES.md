# Dictionnaire de données — SIGIE-Q (partie 5)

_Généré automatiquement depuis la base le 21/12/2026 à 17:13 par `outils/generer_docs.py` — ne pas modifier à la main._

**49 tables, 358 colonnes.**

## Schéma `audit` — Audit

### `audit.Etape_Traitement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_etape` | int | non | PK | identité |
| `id_execution` | int | non | FK → `audit.Execution_Traitement` |  |
| `ordre` | tinyint | non |  |  |
| `etape` | nvarchar(60) | non |  |  |
| `statut` | varchar(6) | non |  |  |
| `duree_ms` | int | non |  |  |
| `lignes` | int | oui |  |  |
| `message` | nvarchar(1000) | oui |  |  |

### `audit.Execution_Traitement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_execution` | int | non | PK | identité |
| `date_cible` | date | non |  |  |
| `debut` | datetime2(3) | non |  |  |
| `fin` | datetime2(3) | oui |  |  |
| `statut` | varchar(8) | non |  |  |
| `message` | nvarchar(1000) | oui |  |  |

### `audit.Journal_DDL`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_ddl` | int | non | PK | identité |
| `horodatage` | datetime2(0) | non |  |  |
| `utilisateur` | sysname | non |  |  |
| `evenement` | nvarchar(100) | non |  |  |
| `objet` | nvarchar(256) | oui |  |  |
| `commande` | nvarchar(max) | oui |  |  |

### `audit.Journal_Erreur`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_erreur` | int | non | PK | identité |
| `horodatage` | datetime2(0) | non |  |  |
| `utilisateur` | sysname | non |  |  |
| `procedure_` | sysname | oui |  |  |
| `numero` | int | oui |  |  |
| `message` | nvarchar(2000) | oui |  |  |

### `audit.Journal_Operation`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_operation` | bigint | non | PK | identité |
| `horodatage` | datetime2(0) | non |  |  |
| `utilisateur` | sysname | non |  |  |
| `operation` | varchar(40) | non |  |  |
| `objet` | nvarchar(200) | oui |  |  |
| `detail` | nvarchar(max) | oui |  |  |

## Schéma `ia` — Intelligence artificielle

### `ia.Entrainement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_entrainement` | int | non | PK | identité |
| `id_modele` | int | non | FK → `ia.Modele` |  |
| `date_entrainement` | datetime2(0) | non |  |  |
| `duree_s` | decimal(8,1) | oui |  |  |
| `nb_epoques` | int | oui |  |  |
| `nb_app` | int | oui |  |  |
| `nb_test` | int | oui |  |  |
| `hyperparametres` | nvarchar(max) | oui |  |  |
| `metriques` | nvarchar(max) | non |  |  |
| `fichier_modele` | nvarchar(260) | oui |  |  |
| `en_production` | bit | non |  |  |

### `ia.Modele`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_modele` | int | non | PK | identité |
| `code` | varchar(20) | non |  |  |
| `nom` | nvarchar(100) | non |  |  |
| `architecture` | nvarchar(200) | non |  |  |
| `sous_partie` | char(3) | non |  |  |
| `tache` | nvarchar(200) | non |  |  |
| `type_probleme` | varchar(15) | non |  |  |

### `ia.Prevision`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_prevision` | bigint | non | PK | identité |
| `id_entrainement` | int | non | FK → `ia.Entrainement` |  |
| `type_prevision` | varchar(22) | non |  |  |
| `id_point` | int | non | FK → `terrain.Point_Surveillance` |  |
| `date_generation` | date | non |  |  |
| `date_cible` | date | non |  |  |
| `horizon_j` | tinyint | non |  |  |
| `valeur` | float | non |  |  |
| `borne_basse` | float | oui |  |  |
| `borne_haute` | float | oui |  |  |

### `ia.Score_Anomalie`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_score` | bigint | non | PK | identité |
| `id_entrainement` | int | non | FK → `ia.Entrainement` |  |
| `type_objet` | varchar(10) | non |  |  |
| `id_objet` | int | non |  |  |
| `date_score` | date | non |  |  |
| `score` | float | non |  |  |
| `seuil` | float | non |  |  |
| `est_anomalie` | bit | non |  |  |
| `detail` | nvarchar(max) | oui |  |  |

### `ia.Tracage`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_tracage` | bigint | non | PK | identité |
| `id_entrainement` | int | non | FK → `ia.Entrainement` |  |
| `id_point` | int | non | FK → `terrain.Point_Surveillance` |  |
| `date_detection` | date | non |  |  |
| `id_source` | int | non | FK → `terrain.Source_Pollution` |  |
| `probabilite` | float | non |  |  |
| `rang` | tinyint | non |  |  |

## Schéma `mesure` — Mesures (sondes, laboratoire, météo)

### `mesure.Evenement_Simule`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_evenement` | int | non | PK | identité |
| `id_source` | int | non | FK → `terrain.Source_Pollution` |  |
| `type_evenement` | varchar(22) | non |  |  |
| `date_debut` | date | non |  |  |
| `duree_j` | tinyint | non |  |  |
| `intensite` | float | non |  |  |
| `description` | nvarchar(200) | oui |  |  |

### `mesure.Mesure_Sonde`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_point` | int | non | PK FK → `terrain.Point_Surveillance` |  |
| `date_mesure` | date | non | PK |  |
| `temperature_c` | decimal(4,1) | oui |  |  |
| `ph` | decimal(4,2) | oui |  |  |
| `conductivite_us` | decimal(7,1) | oui |  |  |
| `turbidite_ntu` | decimal(7,2) | oui |  |  |
| `oxygene_mg_l` | decimal(5,2) | oui |  |  |
| `nitrates_mg_l` | decimal(6,2) | oui |  |  |
| `ammonium_mg_l` | decimal(6,3) | oui |  |  |
| `cot_mg_l` | decimal(5,2) | oui |  |  |
| `chlorophylle_ug_l` | decimal(6,1) | oui |  |  |
| `phycocyanine_ug_l` | decimal(6,2) | oui |  |  |
| `statut_donnee` | varchar(9) | non |  |  |

### `mesure.Meteo`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `date_jour` | date | non | PK |  |
| `pluie_mm` | decimal(5,1) | non |  |  |
| `temperature_air_c` | decimal(4,1) | non |  |  |
| `ensoleillement_h` | decimal(3,1) | non |  |  |

### `mesure.Prelevement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_prelevement` | int | non | PK | identité |
| `id_point` | int | non | FK → `terrain.Point_Surveillance` |  |
| `date_prelevement` | date | non |  |  |
| `laboratoire` | nvarchar(60) | non |  |  |
| `preleveur` | nvarchar(60) | oui |  | masquée (DDM) |
| `statut` | varchar(10) | non |  |  |
| `date_resultat` | date | oui |  |  |

### `mesure.Resultat_Analyse`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_prelevement` | int | non | PK FK → `mesure.Prelevement` |  |
| `id_parametre` | int | non | PK FK → `ref.Parametre_Qualite` |  |
| `valeur` | float | non |  |  |
| `sous_lq` | bit | non |  |  |
| `est_conforme` | bit | non |  |  |
| `classe_qualite` | tinyint | oui |  |  |

## Schéma `pilotage` — Alertes, incidents, interventions

### `pilotage.Abonnement_Alerte`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_abonnement` | int | non | PK | identité |
| `destinataire` | nvarchar(100) | non |  |  |
| `contact` | nvarchar(120) | non |  | masquée (DDM) |
| `canal` | varchar(15) | non |  |  |
| `categorie` | varchar(15) | oui |  |  |
| `niveau_min` | varchar(9) | non |  |  |
| `id_station` | int | oui | FK → `traitement.Station` |  |

### `pilotage.Alerte`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_alerte` | bigint | non | PK | identité |
| `date_alerte` | date | non |  |  |
| `horodatage` | datetime2(0) | non |  |  |
| `categorie` | varchar(15) | non |  |  |
| `niveau` | varchar(9) | non |  |  |
| `origine` | varchar(7) | non |  |  |
| `id_point` | int | oui | FK → `terrain.Point_Surveillance` |  |
| `id_station` | int | oui | FK → `traitement.Station` |  |
| `id_equipement` | int | oui | FK → `traitement.Equipement` |  |
| `message` | nvarchar(500) | non |  |  |
| `traitee` | bit | non |  |  |

### `pilotage.Incident`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_incident` | int | non | PK | identité |
| `date_detection` | date | non |  |  |
| `id_point_detection` | int | non | FK → `terrain.Point_Surveillance` |  |
| `origine_detection` | varchar(5) | non |  |  |
| `score` | float | oui |  |  |
| `signature_observee` | nvarchar(max) | oui |  |  |
| `id_source_presumee` | int | oui | FK → `terrain.Source_Pollution` |  |
| `methode_tracage` | varchar(9) | oui |  |  |
| `confiance` | float | oui |  |  |
| `statut` | varchar(13) | non |  |  |
| `id_evenement_reel` | int | oui | FK → `mesure.Evenement_Simule` |  |

### `pilotage.Intervention`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_intervention` | int | non | PK | identité |
| `type_intervention` | varchar(21) | non |  |  |
| `objet` | nvarchar(250) | non |  |  |
| `priorite` | tinyint | non |  |  |
| `id_alerte` | bigint | oui | FK → `pilotage.Alerte` |  |
| `id_incident` | int | oui | FK → `pilotage.Incident` |  |
| `id_point` | int | oui | FK → `terrain.Point_Surveillance` |  |
| `id_station` | int | oui | FK → `traitement.Station` |  |
| `id_equipement` | int | oui | FK → `traitement.Equipement` |  |
| `date_ouverture` | date | non |  |  |
| `date_cloture` | date | oui |  |  |
| `statut` | varchar(9) | non |  |  |

### `pilotage.Notification`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_notification` | bigint | non | PK | identité |
| `id_alerte` | bigint | non | FK → `pilotage.Alerte` |  |
| `id_abonnement` | int | non | FK → `pilotage.Abonnement_Alerte` |  |
| `statut` | varchar(9) | non |  |  |
| `date_creation` | datetime2(0) | non |  |  |
| `date_envoi` | datetime2(0) | oui |  |  |

### `pilotage.Prevision_Propagation`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_incident` | int | non | PK FK → `pilotage.Incident` |  |
| `id_point` | int | non | PK FK → `terrain.Point_Surveillance` |  |
| `date_arrivee_prevue` | date | non |  |  |
| `attenuation` | decimal(5,3) | non |  |  |

## Schéma `ref` — Référentiels (paramètres, normes, classes)

### `ref.Calendrier`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `date_jour` | date | non | PK |  |
| `annee` | smallint | non |  |  |
| `mois` | tinyint | non |  |  |
| `jour_annee` | smallint | non |  |  |
| `jour_semaine` | tinyint | non |  |  |
| `saison` | varchar(10) | non |  |  |
| `campagne_sucriere` | bit | non |  |  |
| `periode_fertilisation` | bit | non |  |  |

### `ref.Classe_Qualite`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `classe` | tinyint | non | PK |  |
| `libelle` | nvarchar(20) | non |  |  |
| `couleur` | char(7) | non |  |  |

### `ref.Grille_Qualite`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_parametre` | int | non | PK FK → `ref.Parametre_Qualite` |  |
| `classe` | tinyint | non | PK FK → `ref.Classe_Qualite` |  |
| `borne` | float | non |  |  |

### `ref.Norme` — table temporelle (historique automatique)

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_norme` | int | non | PK | identité |
| `id_parametre` | int | non | FK → `ref.Parametre_Qualite` |  |
| `usage` | varchar(12) | non |  |  |
| `valeur_min` | float | oui |  |  |
| `valeur_max` | float | oui |  |  |
| `reference` | nvarchar(150) | non |  |  |
| `valide_depuis` | datetime2(7) | non |  |  |
| `valide_jusqua` | datetime2(7) | non |  |  |

### `ref.Parametre`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `code` | varchar(40) | non | PK |  |
| `valeur` | float | non |  |  |
| `unite` | nvarchar(30) | oui |  |  |
| `description` | nvarchar(300) | non |  |  |

### `ref.Parametre_Qualite`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_parametre` | int | non | PK | identité |
| `code` | varchar(12) | non |  |  |
| `nom` | nvarchar(80) | non |  |  |
| `unite` | nvarchar(20) | non |  |  |
| `famille` | varchar(20) | non |  |  |
| `sens_degradation` | char(1) | non |  |  |
| `mesure_sonde` | bit | non |  |  |
| `limite_quantification` | float | oui |  |  |

## Schéma `reseau` — Réservoirs, secteurs, réseau

### `reseau.Alimentation`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_station` | int | non | PK FK → `traitement.Station` |  |
| `id_reservoir` | int | non | PK FK → `reseau.Reservoir` |  |
| `part_pct` | decimal(5,1) | non |  |  |

### `reseau.Mesure_Reseau`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_secteur` | int | non | PK FK → `reseau.Secteur` |  |
| `date_mesure` | date | non | PK |  |
| `chlore_residuel_mg_l` | decimal(4,2) | non |  |  |
| `turbidite_ntu` | decimal(5,2) | non |  |  |
| `plaintes_gout_odeur` | smallint | non |  |  |

### `reseau.Reservoir`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_reservoir` | int | non | PK | identité |
| `code` | varchar(12) | non |  |  |
| `nom` | nvarchar(100) | non |  |  |
| `capacite_m3` | int | non |  |  |
| `temps_sejour_h` | decimal(5,1) | non |  |  |

### `reseau.Secteur`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_secteur` | int | non | PK | identité |
| `code` | varchar(12) | non |  |  |
| `nom` | nvarchar(100) | non |  |  |
| `population` | int | non |  |  |
| `id_reservoir` | int | non | FK → `reseau.Reservoir` |  |

## Schéma `secu` — Sécurité

### `secu.Utilisateur_Station`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `nom_utilisateur` | sysname | non | PK |  |
| `id_station` | int | non | PK FK → `traitement.Station` |  |

## Schéma `terrain` — Bassin versant, points de surveillance, sources, graphe

### `terrain.Bassin`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_bassin` | int | non | PK | identité |
| `nom` | nvarchar(100) | non |  |  |
| `oued_principal` | nvarchar(60) | non |  |  |
| `superficie_km2` | int | non |  |  |

### `terrain.Ecoulement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `$edge_id` | nvarchar(1000) | non |  |  |
| `$from_id` | nvarchar(1000) | oui |  |  |
| `$to_id` | nvarchar(1000) | oui |  |  |
| `distance_km` | float | non |  |  |
| `temps_transit_h` | float | non |  |  |

### `terrain.Masse_Eau`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_masse_eau` | int | non | PK | identité |
| `id_bassin` | int | non | FK → `terrain.Bassin` |  |
| `code` | varchar(12) | non |  |  |
| `nom` | nvarchar(100) | non |  |  |
| `type_masse` | varchar(8) | non |  |  |

### `terrain.Noeud`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `$node_id` | nvarchar(1000) | non |  |  |
| `code` | varchar(20) | non |  |  |
| `nom` | nvarchar(100) | non |  |  |
| `type_noeud` | varchar(10) | non |  |  |
| `id_objet` | int | non |  |  |

### `terrain.Point_Surveillance`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_point` | int | non | PK | identité |
| `code` | varchar(20) | non |  |  |
| `nom` | nvarchar(100) | non |  |  |
| `type_point` | varchar(15) | non |  |  |
| `id_masse_eau` | int | oui | FK → `terrain.Masse_Eau` |  |
| `pk_km` | decimal(6,1) | oui |  |  |
| `latitude` | decimal(8,5) | non |  |  |
| `longitude` | decimal(8,5) | non |  |  |
| `sonde_continue` | bit | non |  |  |
| `frequence_labo_j` | tinyint | non |  |  |
| `id_station` | int | oui | FK → `traitement.Station` |  |
| `id_secteur` | int | oui | FK → `reseau.Secteur` |  |
| `actif` | bit | non |  |  |

### `terrain.Signature_Source`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_source` | int | non | PK FK → `terrain.Source_Pollution` |  |
| `id_parametre` | int | non | PK FK → `ref.Parametre_Qualite` |  |
| `apport` | float | non |  |  |

### `terrain.Source_Pollution`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_source` | int | non | PK | identité |
| `code` | varchar(20) | non |  |  |
| `nom` | nvarchar(100) | non |  |  |
| `type_source` | varchar(12) | non |  |  |
| `activite` | nvarchar(120) | non |  |  |
| `id_masse_eau` | int | non | FK → `terrain.Masse_Eau` |  |
| `pk_km` | decimal(6,1) | non |  |  |
| `latitude` | decimal(8,5) | non |  |  |
| `longitude` | decimal(8,5) | non |  |  |
| `debit_rejet_m3j` | int | oui |  |  |
| `autorisee` | bit | non |  |  |
| `contact_exploitant` | nvarchar(120) | oui |  | masquée (DDM) |

## Schéma `test` — Tests

### `test.Resultat`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_test` | int | non | PK | identité |
| `groupe` | nvarchar(40) | non |  |  |
| `test` | nvarchar(150) | non |  |  |
| `statut` | varchar(6) | non |  |  |
| `detail` | nvarchar(400) | oui |  |  |
| `horodatage` | datetime2(0) | non |  |  |

## Schéma `traitement` — Station de traitement (5.2)

### `traitement.Equipement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_equipement` | int | non | PK | identité |
| `id_station` | int | non | FK → `traitement.Station` |  |
| `code` | varchar(20) | non |  |  |
| `nom` | nvarchar(100) | non |  |  |
| `type_equipement` | varchar(13) | non |  |  |
| `annee_mise_service` | smallint | non |  |  |
| `seuil_vibration_mm_s` | decimal(4,1) | oui |  |  |

### `traitement.Etape_Filiere`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_etape` | int | non | PK | identité |
| `id_station` | int | non | FK → `traitement.Station` |  |
| `ordre` | tinyint | non |  |  |
| `nom` | nvarchar(60) | non |  |  |
| `role` | nvarchar(250) | non |  |  |

### `traitement.Exploitation`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_exploitation` | int | non | PK | identité |
| `id_station` | int | non | FK → `traitement.Station` |  |
| `date_exploitation` | date | non |  |  |
| `volume_produit_m3` | int | non |  |  |
| `turbidite_brute` | decimal(7,2) | oui |  |  |
| `ph_brut` | decimal(4,2) | oui |  |  |
| `temperature_c` | decimal(4,1) | oui |  |  |
| `cot_brut` | decimal(5,2) | oui |  |  |
| `ammonium_brut` | decimal(6,3) | oui |  |  |
| `nitrates_brut` | decimal(6,2) | oui |  |  |
| `phycocyanine_brute` | decimal(6,2) | oui |  |  |
| `pesticides_brut_ug_l` | decimal(6,3) | oui |  |  |
| `dose_coagulant_mg_l` | decimal(5,1) | non |  |  |
| `dose_cap_mg_l` | decimal(5,1) | non |  |  |
| `dose_chlore_mg_l` | decimal(4,2) | non |  |  |
| `taux_denitratation_pct` | decimal(5,1) | non |  |  |
| `turbidite_traitee` | decimal(5,2) | oui |  |  |
| `cot_traite` | decimal(5,2) | oui |  |  |
| `chlore_residuel_mg_l` | decimal(4,2) | oui |  |  |
| `aluminium_ug_l` | decimal(6,1) | oui |  |  |
| `thm_ug_l` | decimal(6,1) | oui |  |  |
| `nitrates_traite` | decimal(6,2) | oui |  |  |
| `pesticides_traite_ug_l` | decimal(6,3) | oui |  |  |
| `ecoli_traite` | smallint | oui |  |  |
| `energie_kwh` | int | non |  |  |
| `cout_reactifs_dh` | decimal(10,2) | non |  |  |
| `mode_pilotage` | varchar(9) | non |  |  |

### `traitement.Lot_Production`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_lot` | int | non | PK | identité |
| `id_station` | int | non | FK → `traitement.Station` |  |
| `date_production` | date | non |  |  |
| `volume_m3` | int | non |  |  |
| `conforme` | bit | non |  |  |
| `motif_non_conformite` | nvarchar(300) | oui |  |  |

### `traitement.Mesure_Equipement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_equipement` | int | non | PK FK → `traitement.Equipement` |  |
| `date_mesure` | date | non | PK |  |
| `vibration_mm_s` | decimal(5,2) | oui |  |  |
| `temperature_palier_c` | decimal(5,1) | oui |  |  |
| `courant_a` | decimal(6,1) | oui |  |  |
| `debit_m3h` | decimal(7,1) | oui |  |  |
| `perte_charge_m` | decimal(4,2) | oui |  |  |
| `heures_marche` | decimal(4,1) | non |  |  |

### `traitement.Panne`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_panne` | int | non | PK | identité |
| `id_equipement` | int | non | FK → `traitement.Equipement` |  |
| `date_panne` | date | non |  |  |
| `duree_arret_h` | smallint | non |  |  |
| `type_panne` | nvarchar(60) | non |  |  |
| `description` | nvarchar(200) | oui |  |  |

### `traitement.Reactif`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_reactif` | int | non | PK | identité |
| `code` | varchar(12) | non |  |  |
| `nom` | nvarchar(80) | non |  |  |
| `usage` | nvarchar(150) | non |  |  |
| `cout_dh_kg` | decimal(8,2) | non |  |  |

### `traitement.Recommandation_Dosage`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_recommandation` | int | non | PK | identité |
| `id_station` | int | non | FK → `traitement.Station` |  |
| `date_cible` | date | non |  |  |
| `origine` | varchar(5) | non |  |  |
| `dose_coagulant_mg_l` | decimal(5,1) | non |  |  |
| `dose_cap_mg_l` | decimal(5,1) | non |  |  |
| `dose_chlore_mg_l` | decimal(4,2) | non |  |  |
| `taux_denitratation_pct` | decimal(5,1) | non |  |  |
| `turbidite_prevue` | decimal(5,2) | oui |  |  |
| `thm_prevu` | decimal(6,1) | oui |  |  |
| `chlore_residuel_prevu` | decimal(4,2) | oui |  |  |
| `nitrates_prevu` | decimal(6,2) | oui |  |  |
| `cout_prevu_dh` | decimal(10,2) | non |  |  |
| `cout_operateur_dh` | decimal(10,2) | oui |  |  |
| `id_entrainement` | int | oui |  |  |
| `statut` | varchar(9) | non |  |  |

### `traitement.Station`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_station` | int | non | PK | identité |
| `code` | varchar(12) | non |  |  |
| `nom` | nvarchar(100) | non |  |  |
| `type_ressource` | varchar(12) | non |  |  |
| `capacite_m3j` | int | non |  |  |
| `filiere` | nvarchar(300) | non |  |  |
| `mise_en_service` | smallint | non |  |  |

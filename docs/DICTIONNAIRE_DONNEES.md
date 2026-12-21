# Dictionnaire de données — SIGIE

_Généré automatiquement depuis la base le 20/12/2026 à 18:27 par `outils/generer_docs.py` — ne pas modifier à la main._

**61 tables, 421 colonnes.**

## Schéma `assain` — Assainissement

### `assain.Station_Epuration`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_step` | int | non | PK FK → `nan` | identité |
| `nom` | nvarchar(100) | non | FK → `nan` |  |
| `id_zone` | int | non | FK → `distrib.Zone_Consommation.id_zone` |  |
| `capacite_m3_jour` | decimal(12,2) | non | FK → `nan` |  |
| `niveau_traitement` | varchar(12) | non | FK → `nan` |  |
| `usage_reutilisation` | nvarchar(100) | oui | FK → `nan` |  |

### `assain.Traitement_STEP`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_traitement` | bigint | non | PK FK → `nan` | identité |
| `id_step` | int | non | FK → `assain.Station_Epuration.id_step` |  |
| `date_traitement` | date | non | FK → `nan` |  |
| `volume_entrant_m3` | decimal(12,2) | non | FK → `nan` |  |
| `volume_traite_m3` | decimal(12,2) | non | FK → `nan` |  |
| `volume_reutilise_m3` | decimal(12,2) | non | FK → `nan` |  |
| `dbo5_sortie_mgl` | decimal(6,2) | non | FK → `nan` |  |

## Schéma `audit` — Audit

### `audit.Etape_Traitement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `ordre` | int | non | PK FK → `nan` |  |
| `libelle` | nvarchar(100) | non | FK → `nan` |  |
| `commande` | nvarchar(MAX) | non | FK → `nan` |  |
| `active` | bit | non | FK → `nan` |  |

### `audit.Execution_Traitement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_execution` | bigint | non | PK FK → `nan` | identité |
| `id_lot` | uniqueidentifier | non | FK → `nan` |  |
| `etape` | nvarchar(100) | non | FK → `nan` |  |
| `debut` | datetime2 | non | FK → `nan` |  |
| `fin` | datetime2 | oui | FK → `nan` |  |
| `duree_ms` | int | oui | FK → `nan` | calculée |
| `statut` | varchar(10) | non | FK → `nan` |  |
| `message` | nvarchar(1000) | oui | FK → `nan` |  |

### `audit.Journal_DDL`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_ddl` | bigint | non | PK FK → `nan` | identité |
| `date_ddl` | datetime2 | non | FK → `nan` |  |
| `utilisateur` | nvarchar(128) | non | FK → `nan` |  |
| `evenement` | nvarchar(100) | non | FK → `nan` |  |
| `objet` | nvarchar(260) | oui | FK → `nan` |  |
| `commande` | nvarchar(MAX) | oui | FK → `nan` |  |

### `audit.Journal_Erreur`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_erreur` | bigint | non | PK FK → `nan` | identité |
| `date_erreur` | datetime2 | non | FK → `nan` |  |
| `utilisateur` | nvarchar(128) | non | FK → `nan` |  |
| `objet` | nvarchar(128) | oui | FK → `nan` |  |
| `numero` | int | oui | FK → `nan` |  |
| `severite` | int | oui | FK → `nan` |  |
| `ligne` | int | oui | FK → `nan` |  |
| `message` | nvarchar(4000) | oui | FK → `nan` |  |
| `contexte` | nvarchar(400) | oui | FK → `nan` |  |

### `audit.Journal_Operation`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_journal` | bigint | non | PK FK → `nan` | identité |
| `date_op` | datetime2 | non | FK → `nan` |  |
| `utilisateur` | nvarchar(128) | non | FK → `nan` |  |
| `operation` | varchar(50) | non | FK → `nan` |  |
| `details` | nvarchar(500) | oui | FK → `nan` |  |

## Schéma `distrib` — Distribution

### `distrib.Abonne`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_abonne` | int | non | PK FK → `nan` | identité |
| `numero_contrat` | char(10) | non | FK → `nan` |  |
| `nom_complet` | nvarchar(100) | non | FK → `nan` | masquée (DDM) |
| `cin` | varchar(10) | non | FK → `nan` | masquée (DDM) |
| `telephone` | varchar(15) | oui | FK → `nan` | masquée (DDM) |
| `email` | varchar(120) | oui | FK → `nan` | masquée (DDM) |
| `id_secteur` | int | non | FK → `distrib.Secteur_Reseau.id_secteur` |  |
| `type_abonne` | varchar(15) | non | FK → `nan` |  |
| `taille_foyer` | tinyint | oui | FK → `nan` |  |
| `date_abonnement` | date | non | FK → `nan` |  |
| `actif` | bit | non | FK → `nan` |  |

### `distrib.Alimente`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `graph_id_627D4637E3FC432CA6B62A777F4BA082` | bigint | non | FK → `nan` |  |
| `$edge_id_8C9CC1F5EEBC4363858B0B62F05EA631` | nvarchar(1000) | non | FK → `nan` |  |
| `from_obj_id_4188A65D9A0A4E1F9B659C6FD32B91AB` | int | non | FK → `nan` |  |
| `from_id_185E703BEA0743B8A7B446827792D6E8` | bigint | non | FK → `nan` |  |
| `$from_id_1359A375E4BB4958A3EB1CA917A70F55` | nvarchar(1000) | oui | FK → `nan` |  |
| `to_obj_id_EA279006FC6A4F13B41F7A97D0AF0FD0` | int | non | FK → `nan` |  |
| `to_id_A3D8BB4EC9DC440184F216F6E6AFCB2B` | bigint | non | FK → `nan` |  |
| `$to_id_1E1F7458BF664D08ABAB8023A8F9C6CB` | nvarchar(1000) | oui | FK → `nan` |  |
| `capacite_m3_jour` | decimal(12,2) | oui | FK → `nan` |  |

### `distrib.Anomalie_Compteur`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_anomalie` | int | non | PK FK → `nan` | identité |
| `id_abonne` | int | non | FK → `distrib.Abonne.id_abonne` |  |
| `type_anomalie` | varchar(25) | non | FK → `nan` |  |
| `debut` | date | non | FK → `nan` |  |

### `distrib.Barrage_Zone`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_barrage` | int | non | PK FK → `hydro.Barrage.id_barrage` |  |
| `id_zone` | int | non | PK FK → `distrib.Zone_Consommation.id_zone` |  |
| `part_pct` | decimal(5,2) | non | FK → `nan` |  |

### `distrib.Consommation_Quotidienne`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_conso` | bigint | non | PK FK → `nan` | identité |
| `id_zone` | int | non | FK → `distrib.Zone_Consommation.id_zone` |  |
| `date_conso` | date | non | FK → `nan` |  |
| `volume_m3` | decimal(14,2) | non | FK → `nan` |  |

### `distrib.Evenement_Fuite`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_fuite` | int | non | PK FK → `nan` | identité |
| `id_secteur` | int | non | FK → `distrib.Secteur_Reseau.id_secteur` |  |
| `date_debut` | date | non | FK → `nan` |  |
| `date_fin` | date | non | FK → `nan` |  |
| `debit_m3h` | decimal(8,2) | non | FK → `nan` |  |
| `origine` | varchar(12) | non | FK → `nan` |  |

### `distrib.Facture`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_facture` | bigint | non | PK FK → `nan` | identité |
| `id_abonne` | int | non | FK → `distrib.Abonne.id_abonne` |  |
| `periode` | date | non | FK → `nan` |  |
| `conso_m3` | decimal(8,2) | non | FK → `nan` |  |
| `montant_dh` | decimal(10,2) | non | FK → `nan` |  |
| `date_emission` | date | non | FK → `nan` |  |
| `statut` | varchar(10) | non | FK → `nan` |  |

### `distrib.Liaison_Hydraulique`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_amont` | int | non | PK FK → `distrib.Ouvrage.id_ouvrage` |  |
| `id_aval` | int | non | PK FK → `distrib.Ouvrage.id_ouvrage` |  |
| `capacite_m3_jour` | decimal(12,2) | oui | FK → `nan` |  |

### `distrib.Mesure_Secteur`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_mesure` | bigint | non | PK FK → `nan` | identité |
| `id_secteur` | int | non | FK → `distrib.Secteur_Reseau.id_secteur` |  |
| `date_mesure` | date | non | FK → `nan` |  |
| `volume_injecte_m3` | decimal(14,2) | non | FK → `nan` |  |
| `volume_facture_m3` | decimal(14,2) | non | FK → `nan` |  |
| `debit_nocturne_min_m3h` | decimal(8,2) | non | FK → `nan` |  |
| `pression_moy_bar` | decimal(4,2) | non | FK → `nan` |  |
| `volume_non_facture_m3` | decimal(15,2) | oui | FK → `nan` | calculée |

### `distrib.Nappe_Zone`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_nappe` | int | non | PK FK → `hydro.Nappe.id_nappe` |  |
| `id_zone` | int | non | PK FK → `distrib.Zone_Consommation.id_zone` |  |
| `part_pct` | decimal(5,2) | non | FK → `nan` |  |

### `distrib.NoeudHydraulique`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `graph_id_B03471116EA14A78B3D75883C36F677D` | bigint | non | FK → `nan` |  |
| `$node_id_BA0BFD3567074CD2B79647F1B45CFF71` | nvarchar(1000) | non | FK → `nan` |  |
| `id_ouvrage` | int | non | PK FK → `nan` |  |
| `code` | varchar(20) | non | FK → `nan` |  |
| `nom` | nvarchar(120) | non | FK → `nan` |  |
| `type_ouvrage` | varchar(20) | non | FK → `nan` |  |
| `population` | int | oui | FK → `nan` |  |

### `distrib.Ouvrage`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_ouvrage` | int | non | PK FK → `nan` | identité |
| `code` | varchar(20) | non | FK → `nan` |  |
| `nom` | nvarchar(120) | non | FK → `nan` |  |
| `type_ouvrage` | varchar(20) | non | FK → `nan` |  |
| `id_region` | int | non | FK → `ref.Region.id_region` |  |
| `population_desservie` | int | oui | FK → `nan` |  |
| `en_service` | bit | non | FK → `nan` |  |

### `distrib.Secteur_Reseau`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_secteur` | int | non | PK FK → `nan` | identité |
| `code` | varchar(12) | non | FK → `nan` |  |
| `nom` | nvarchar(100) | non | FK → `nan` |  |
| `id_zone` | int | non | FK → `distrib.Zone_Consommation.id_zone` |  |
| `part_zone_pct` | decimal(5,2) | non | FK → `nan` |  |
| `longueur_reseau_km` | decimal(8,1) | non | FK → `nan` |  |
| `taux_pertes_base` | decimal(4,3) | non | FK → `nan` |  |
| `mnf_ref_m3h` | decimal(8,2) | non | FK → `nan` |  |
| `pression_ref_bar` | decimal(4,2) | non | FK → `nan` |  |
| `nb_branchements` | int | oui | FK → `nan` |  |

### `distrib.Tranche_Tarifaire` — table temporelle (historique automatique)

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_tranche` | int | non | PK FK → `nan` | identité |
| `type_abonne` | varchar(15) | non | FK → `nan` |  |
| `borne_inf_m3` | decimal(8,2) | non | FK → `nan` |  |
| `borne_sup_m3` | decimal(8,2) | oui | FK → `nan` |  |
| `prix_m3_dh` | decimal(6,2) | non | FK → `nan` |  |
| `libelle` | nvarchar(50) | non | FK → `nan` |  |
| `valide_depuis` | datetime2 | non | FK → `nan` |  |
| `valide_jusqua` | datetime2 | non | FK → `nan` |  |

### `distrib.Zone_Consommation` — table temporelle (historique automatique)

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_zone` | int | non | PK FK → `nan` | identité |
| `nom` | nvarchar(100) | non | FK → `nan` |  |
| `id_region` | int | non | FK → `ref.Region.id_region` |  |
| `type_zone` | varchar(20) | non | FK → `nan` |  |
| `population` | int | oui | FK → `nan` |  |
| `besoin_ref_m3_jour` | decimal(12,2) | non | FK → `nan` |  |
| `coef_restriction` | decimal(3,2) | non | FK → `nan` |  |
| `surface_irriguee_ha` | int | oui | FK → `nan` |  |
| `culture_principale` | varchar(20) | oui | FK → `nan` |  |
| `efficience_irrigation` | decimal(3,2) | oui | FK → `nan` |  |
| `valide_depuis` | datetime2 | non | FK → `nan` |  |
| `valide_jusqua` | datetime2 | non | FK → `nan` |  |

## Schéma `hydro` — Ressources en eau

### `hydro.Barrage`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_barrage` | int | non | PK FK → `nan` | identité |
| `nom` | nvarchar(100) | non | FK → `nan` |  |
| `id_region` | int | non | FK → `ref.Region.id_region` |  |
| `id_montagne` | int | oui | FK → `hydro.Montagne.id_montagne` |  |
| `oued` | nvarchar(60) | oui | FK → `nan` |  |
| `annee_mise_service` | smallint | oui | FK → `nan` |  |
| `capacite_mm3` | decimal(10,2) | non | FK → `nan` |  |
| `volume_actuel_mm3` | decimal(12,4) | non | FK → `nan` |  |
| `surface_bassin_km2` | decimal(10,2) | non | FK → `nan` |  |
| `coef_ruissellement` | decimal(4,3) | non | FK → `nan` |  |
| `seuil_alerte_pct` | decimal(5,2) | non | FK → `nan` |  |
| `seuil_critique_pct` | decimal(5,2) | non | FK → `nan` |  |
| `capacite_initiale_mm3` | decimal(10,2) | oui | FK → `nan` |  |
| `taux_envasement_pct_an` | decimal(4,2) | oui | FK → `nan` |  |
| `taux_pct` | decimal(5,2) | oui | FK → `nan` | calculée |

### `hydro.Courbe_Gestion`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_barrage` | int | non | PK FK → `hydro.Barrage.id_barrage` |  |
| `mois` | tinyint | non | PK FK → `nan` |  |
| `taux_cible_pct` | decimal(5,2) | non | FK → `nan` |  |

### `hydro.Enneigement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_mesure` | bigint | non | PK FK → `nan` | identité |
| `id_montagne` | int | non | FK → `hydro.Montagne.id_montagne` |  |
| `date_mesure` | date | non | FK → `nan` |  |
| `epaisseur_cm` | decimal(6,2) | non | FK → `nan` |  |
| `surface_enneigee_km2` | decimal(10,2) | non | FK → `nan` |  |
| `temperature_c` | decimal(4,1) | oui | FK → `nan` |  |

### `hydro.Liaison_Transfert`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_liaison` | int | non | PK FK → `nan` | identité |
| `id_barrage_source` | int | non | FK → `hydro.Barrage.id_barrage` |  |
| `id_barrage_cible` | int | non | FK → `hydro.Barrage.id_barrage` |  |
| `capacite_mm3_jour` | decimal(8,4) | non | FK → `nan` |  |
| `energie_kwh_m3` | decimal(5,3) | non | FK → `nan` |  |
| `libelle` | nvarchar(150) | non | FK → `nan` |  |

### `hydro.Mesure_Barrage`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_mesure` | bigint | non | PK FK → `nan` | identité |
| `id_barrage` | int | non | FK → `hydro.Barrage.id_barrage` |  |
| `date_mesure` | date | non | FK → `nan` |  |
| `volume_mm3` | decimal(12,4) | non | FK → `nan` |  |
| `apport_mm3` | decimal(12,4) | non | FK → `nan` |  |
| `lacher_mm3` | decimal(12,4) | non | FK → `nan` |  |
| `evaporation_mm3` | decimal(12,4) | non | FK → `nan` |  |
| `deversement_mm3` | decimal(12,4) | non | FK → `nan` |  |

### `hydro.Mesure_Nappe`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_mesure` | bigint | non | PK FK → `nan` | identité |
| `id_nappe` | int | non | FK → `hydro.Nappe.id_nappe` |  |
| `date_mesure` | date | non | FK → `nan` |  |
| `profondeur_m` | decimal(9,4) | non | FK → `nan` |  |
| `prelevement_m3` | decimal(14,2) | non | FK → `nan` |  |
| `recharge_m3` | decimal(14,2) | non | FK → `nan` |  |

### `hydro.Montagne`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_montagne` | int | non | PK FK → `nan` | identité |
| `nom` | nvarchar(100) | non | FK → `nan` |  |
| `id_region` | int | non | FK → `ref.Region.id_region` |  |
| `altitude_max_m` | int | non | FK → `nan` |  |
| `surface_bassin_km2` | decimal(10,2) | non | FK → `nan` |  |

### `hydro.Nappe`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_nappe` | int | non | PK FK → `nan` | identité |
| `nom` | nvarchar(100) | non | FK → `nan` |  |
| `id_region` | int | non | FK → `ref.Region.id_region` |  |
| `superficie_km2` | decimal(10,2) | non | FK → `nan` |  |
| `porosite_efficace` | decimal(4,3) | non | FK → `nan` |  |
| `coef_infiltration` | decimal(4,3) | non | FK → `nan` |  |
| `profondeur_actuelle_m` | decimal(9,4) | non | FK → `nan` |  |
| `profondeur_critique_m` | decimal(7,2) | non | FK → `nan` |  |

### `hydro.Pluviometrie`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_mesure` | bigint | non | PK FK → `nan` | identité |
| `id_station` | int | non | FK → `hydro.Station_Meteo.id_station` |  |
| `date_mesure` | date | non | FK → `nan` |  |
| `pluie_mm` | decimal(6,2) | non | FK → `nan` |  |
| `temperature_c` | decimal(4,1) | oui | FK → `nan` |  |

### `hydro.Station_Meteo`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_station` | int | non | PK FK → `nan` | identité |
| `nom` | nvarchar(100) | non | FK → `nan` |  |
| `id_region` | int | non | FK → `ref.Region.id_region` |  |
| `altitude_m` | int | non | FK → `nan` |  |
| `latitude` | decimal(8,5) | oui | FK → `nan` |  |
| `longitude` | decimal(8,5) | oui | FK → `nan` |  |

## Schéma `ia` — Intelligence artificielle

### `ia.Entrainement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_entrainement` | int | non | PK FK → `nan` | identité |
| `id_modele` | int | non | FK → `ia.Modele.id_modele` |  |
| `date_entrainement` | datetime2 | non | FK → `nan` |  |
| `duree_s` | decimal(8,1) | non | FK → `nan` |  |
| `nb_epoques` | int | oui | FK → `nan` |  |
| `nb_app` | int | non | FK → `nan` |  |
| `nb_test` | int | non | FK → `nan` |  |
| `hyperparametres` | nvarchar(MAX) | non | FK → `nan` |  |
| `metriques` | nvarchar(MAX) | non | FK → `nan` |  |
| `fichier_modele` | nvarchar(260) | oui | FK → `nan` |  |
| `en_production` | bit | non | FK → `nan` |  |

### `ia.Modele`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_modele` | int | non | PK FK → `nan` | identité |
| `code` | varchar(30) | non | FK → `nan` |  |
| `tache` | nvarchar(100) | non | FK → `nan` |  |
| `architecture` | nvarchar(200) | non | FK → `nan` |  |
| `type_probleme` | varchar(20) | non | FK → `nan` |  |

### `ia.Prevision`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_prevision` | bigint | non | PK FK → `nan` | identité |
| `type_prevision` | varchar(20) | non | FK → `nan` |  |
| `id_objet` | int | non | FK → `nan` |  |
| `date_cible` | date | non | FK → `nan` |  |
| `valeur` | decimal(16,4) | non | FK → `nan` |  |
| `borne_basse` | decimal(16,4) | oui | FK → `nan` |  |
| `borne_haute` | decimal(16,4) | oui | FK → `nan` |  |
| `id_entrainement` | int | non | FK → `ia.Entrainement.id_entrainement` |  |
| `date_generation` | datetime2 | non | FK → `nan` |  |

### `ia.Score_Abonne`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_score` | bigint | non | PK FK → `nan` | identité |
| `id_abonne` | int | non | FK → `distrib.Abonne.id_abonne` |  |
| `score` | decimal(12,6) | non | FK → `nan` |  |
| `seuil` | decimal(12,6) | non | FK → `nan` |  |
| `est_suspect` | bit | oui | FK → `nan` | calculée |
| `segment` | tinyint | oui | FK → `nan` |  |
| `anomalie_probable` | varchar(25) | oui | FK → `nan` |  |
| `perte_estimee_dh` | decimal(10,2) | oui | FK → `nan` |  |
| `id_entrainement` | int | non | FK → `ia.Entrainement.id_entrainement` |  |

### `ia.Score_Anomalie`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_score` | bigint | non | PK FK → `nan` | identité |
| `id_secteur` | int | non | FK → `distrib.Secteur_Reseau.id_secteur` |  |
| `date_mesure` | date | non | FK → `nan` |  |
| `score` | decimal(12,6) | non | FK → `nan` |  |
| `seuil` | decimal(12,6) | non | FK → `nan` |  |
| `est_anomalie` | bit | oui | FK → `nan` | calculée |
| `id_entrainement` | int | non | FK → `ia.Entrainement.id_entrainement` |  |
| `traite` | bit | non | FK → `nan` |  |

## Schéma `mer` — Eau de mer

### `mer.Production_Dessalement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_prod` | bigint | non | PK FK → `nan` | identité |
| `id_station_dess` | int | non | FK → `mer.Station_Dessalement.id_station_dess` |  |
| `date_prod` | date | non | FK → `nan` |  |
| `volume_m3` | decimal(12,2) | non | FK → `nan` |  |
| `statut` | varchar(12) | non | FK → `nan` |  |

### `mer.Station_Dessalement`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_station_dess` | int | non | PK FK → `nan` | identité |
| `nom` | nvarchar(100) | non | FK → `nan` |  |
| `id_region` | int | non | FK → `ref.Region.id_region` |  |
| `technologie` | varchar(30) | non | FK → `nan` |  |
| `capacite_m3_jour` | decimal(12,2) | non | FK → `nan` |  |
| `cout_m3_dh` | decimal(6,2) | non | FK → `nan` |  |
| `energie_kwh_m3` | decimal(5,2) | non | FK → `nan` |  |
| `part_renouvelable_pct` | decimal(5,2) | non | FK → `nan` |  |

## Schéma `pilotage` — Pilotage et décision

### `pilotage.Abonnement_Alerte`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_abonnement` | int | non | PK FK → `nan` | identité |
| `destinataire` | nvarchar(120) | non | FK → `nan` |  |
| `canal` | varchar(16) | non | FK → `nan` |  |
| `id_region` | int | oui | FK → `ref.Region.id_region` |  |
| `categorie` | varchar(30) | oui | FK → `nan` |  |
| `niveau_min` | varchar(10) | non | FK → `nan` |  |
| `actif` | bit | non | FK → `nan` |  |

### `pilotage.Affectation`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_affectation` | bigint | non | PK FK → `nan` | identité |
| `date_affectation` | date | non | FK → `nan` |  |
| `id_intervention` | bigint | non | FK → `pilotage.Intervention.id_intervention` |  |
| `id_equipe` | int | non | FK → `pilotage.Equipe.id_equipe` |  |
| `ordre_passage` | int | non | FK → `nan` |  |
| `heures` | decimal(4,1) | non | FK → `nan` |  |
| `valeur_dh` | decimal(12,2) | non | FK → `nan` |  |

### `pilotage.Alerte`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_alerte` | bigint | non | PK FK → `nan` | identité |
| `date_alerte` | datetime2 | non | FK → `nan` |  |
| `date_concernee` | date | non | FK → `nan` |  |
| `categorie` | varchar(30) | non | FK → `nan` |  |
| `niveau` | varchar(10) | non | FK → `nan` |  |
| `id_region` | int | oui | FK → `ref.Region.id_region` |  |
| `id_barrage` | int | oui | FK → `hydro.Barrage.id_barrage` |  |
| `id_zone` | int | oui | FK → `distrib.Zone_Consommation.id_zone` |  |
| `id_secteur` | int | oui | FK → `distrib.Secteur_Reseau.id_secteur` |  |
| `id_nappe` | int | oui | FK → `hydro.Nappe.id_nappe` |  |
| `id_point` | int | oui | FK → `qualite.Point_Controle.id_point` |  |
| `message` | nvarchar(400) | non | FK → `nan` |  |
| `traitee` | bit | non | FK → `nan` |  |

### `pilotage.Allocation_Eau`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_allocation` | bigint | non | PK FK → `nan` | identité |
| `id_barrage` | int | non | FK → `hydro.Barrage.id_barrage` |  |
| `id_zone` | int | non | FK → `distrib.Zone_Consommation.id_zone` |  |
| `date_allocation` | date | non | FK → `nan` |  |
| `volume_m3` | decimal(14,2) | non | FK → `nan` |  |
| `date_saisie` | datetime2 | non | FK → `nan` |  |
| `saisi_par` | nvarchar(128) | non | FK → `nan` |  |

### `pilotage.Equipe`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_equipe` | int | non | PK FK → `nan` | identité |
| `nom` | nvarchar(60) | non | FK → `nan` |  |
| `id_region` | int | non | FK → `ref.Region.id_region` |  |
| `heures_jour` | decimal(4,1) | non | FK → `nan` |  |

### `pilotage.Intervention`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_intervention` | bigint | non | PK FK → `nan` | identité |
| `type_intervention` | varchar(12) | non | FK → `nan` |  |
| `priorite` | tinyint | non | FK → `nan` |  |
| `statut` | varchar(10) | non | FK → `nan` |  |
| `id_region` | int | non | FK → `ref.Region.id_region` |  |
| `id_secteur` | int | oui | FK → `distrib.Secteur_Reseau.id_secteur` |  |
| `id_point` | int | oui | FK → `qualite.Point_Controle.id_point` |  |
| `id_alerte` | bigint | oui | FK → `pilotage.Alerte.id_alerte` |  |
| `id_abonne` | int | oui | FK → `distrib.Abonne.id_abonne` |  |
| `description` | nvarchar(400) | non | FK → `nan` |  |
| `volume_perdu_estime_m3` | decimal(12,2) | oui | FK → `nan` |  |
| `date_ouverture` | datetime2 | non | FK → `nan` |  |
| `date_cloture` | datetime2 | oui | FK → `nan` |  |
| `rapport_cloture` | nvarchar(400) | oui | FK → `nan` |  |

### `pilotage.KPI_Journalier`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_kpi` | bigint | non | PK FK → `nan` | identité |
| `date_kpi` | date | non | FK → `nan` |  |
| `code_kpi` | varchar(40) | non | FK → `nan` |  |
| `perimetre` | varchar(10) | non | FK → `nan` |  |
| `valeur` | decimal(18,4) | oui | FK → `nan` |  |
| `unite` | nvarchar(20) | oui | FK → `nan` |  |

### `pilotage.Notification`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_notification` | bigint | non | PK FK → `nan` | identité |
| `id_alerte` | bigint | non | FK → `pilotage.Alerte.id_alerte` |  |
| `id_abonnement` | int | non | FK → `pilotage.Abonnement_Alerte.id_abonnement` |  |
| `statut` | varchar(10) | non | FK → `nan` |  |
| `tentatives` | tinyint | non | FK → `nan` |  |
| `date_creation` | datetime2 | non | FK → `nan` |  |
| `date_envoi` | datetime2 | oui | FK → `nan` |  |

### `pilotage.Plan_Transfert`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_plan` | bigint | non | PK FK → `nan` | identité |
| `date_plan` | date | non | FK → `nan` |  |
| `id_liaison` | int | non | FK → `hydro.Liaison_Transfert.id_liaison` |  |
| `volume_mm3` | decimal(10,4) | non | FK → `nan` |  |
| `nb_jours` | int | non | FK → `nan` |  |
| `energie_mwh` | decimal(12,2) | non | FK → `nan` |  |
| `statut` | varchar(10) | non | FK → `nan` |  |
| `justification` | nvarchar(400) | non | FK → `nan` |  |

### `pilotage.Scenario`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_scenario` | int | non | PK FK → `nan` | identité |
| `nom` | nvarchar(100) | non | FK → `nan` |  |
| `parametres` | nvarchar(1000) | non | FK → `nan` |  |
| `date_execution` | datetime2 | non | FK → `nan` |  |
| `duree_ms` | int | oui | FK → `nan` |  |
| `execute_par` | nvarchar(128) | non | FK → `nan` |  |

### `pilotage.Scenario_MonteCarlo`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_scenario` | int | non | PK FK → `pilotage.Scenario.id_scenario` |  |
| `id_barrage` | int | non | PK FK → `hydro.Barrage.id_barrage` |  |
| `nb_tirages` | int | non | FK → `nan` |  |
| `prob_sous_critique_pct` | decimal(5,1) | non | FK → `nan` |  |
| `taux_final_p10` | decimal(5,2) | non | FK → `nan` |  |
| `taux_final_p50` | decimal(5,2) | non | FK → `nan` |  |
| `taux_final_p90` | decimal(5,2) | non | FK → `nan` |  |
| `jours_critiques_moyens` | decimal(7,1) | non | FK → `nan` |  |

### `pilotage.Scenario_Resultat`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_scenario` | int | non | PK FK → `pilotage.Scenario.id_scenario` |  |
| `id_barrage` | int | non | PK FK → `hydro.Barrage.id_barrage` |  |
| `volume_initial_mm3` | decimal(12,2) | non | FK → `nan` |  |
| `volume_final_mm3` | decimal(12,2) | non | FK → `nan` |  |
| `taux_final_pct` | decimal(5,2) | non | FK → `nan` |  |
| `taux_min_pct` | decimal(5,2) | non | FK → `nan` |  |
| `jours_sous_critique` | int | non | FK → `nan` |  |
| `date_seuil_critique` | date | oui | FK → `nan` |  |

## Schéma `qualite` — Qualité de l'eau

### `qualite.Analyse`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_analyse` | bigint | non | PK FK → `nan` | identité |
| `id_point` | int | non | FK → `qualite.Point_Controle.id_point` |  |
| `date_prelevement` | date | non | FK → `nan` |  |
| `ph` | decimal(4,2) | non | FK → `nan` |  |
| `turbidite_ntu` | decimal(7,2) | non | FK → `nan` |  |
| `chlore_mgl` | decimal(5,2) | non | FK → `nan` |  |
| `nitrates_mgl` | decimal(6,2) | non | FK → `nan` |  |
| `conductivite_uscm` | decimal(7,1) | non | FK → `nan` |  |
| `temperature_c` | decimal(4,1) | non | FK → `nan` |  |
| `coliformes_ufc` | int | oui | FK → `nan` |  |
| `statut` | varchar(16) | non | FK → `nan` |  |
| `non_conformites` | nvarchar(200) | oui | FK → `nan` |  |

### `qualite.Norme`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `parametre` | varchar(30) | non | PK FK → `nan` |  |
| `libelle` | nvarchar(60) | non | FK → `nan` |  |
| `unite` | nvarchar(20) | non | FK → `nan` |  |
| `valeur_min` | decimal(10,3) | oui | FK → `nan` |  |
| `valeur_max` | decimal(10,3) | oui | FK → `nan` |  |
| `gravite` | varchar(10) | non | FK → `nan` |  |

### `qualite.Point_Controle`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_point` | int | non | PK FK → `nan` | identité |
| `code` | varchar(12) | non | FK → `nan` |  |
| `nom` | nvarchar(120) | non | FK → `nan` |  |
| `type_point` | varchar(20) | non | FK → `nan` |  |
| `id_region` | int | non | FK → `ref.Region.id_region` |  |
| `id_secteur` | int | oui | FK → `distrib.Secteur_Reseau.id_secteur` |  |

## Schéma `ref` — Référentiels

### `ref.Calendrier`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `date_jour` | date | non | PK FK → `nan` |  |
| `annee` | smallint | non | FK → `nan` |  |
| `mois` | tinyint | non | FK → `nan` |  |
| `jour_semaine` | tinyint | non | FK → `nan` |  |
| `est_weekend` | bit | non | FK → `nan` |  |
| `est_ferie` | bit | non | FK → `nan` |  |
| `libelle_ferie` | nvarchar(60) | oui | FK → `nan` |  |
| `est_ramadan` | bit | non | FK → `nan` |  |
| `saison` | varchar(10) | non | FK → `nan` |  |

### `ref.Coefficient_Cultural`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `culture` | varchar(20) | non | PK FK → `nan` |  |
| `mois` | tinyint | non | PK FK → `nan` |  |
| `kc` | decimal(4,2) | non | FK → `nan` |  |

### `ref.Normale_Pluie`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_region` | int | non | PK FK → `ref.Region.id_region` |  |
| `mois` | tinyint | non | PK FK → `nan` |  |
| `pluie_normale_mm` | decimal(6,2) | non | FK → `nan` |  |

### `ref.Parametre`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `cle` | varchar(50) | non | PK FK → `nan` |  |
| `valeur` | decimal(18,4) | non | FK → `nan` |  |
| `unite` | nvarchar(20) | oui | FK → `nan` |  |
| `description` | nvarchar(300) | non | FK → `nan` |  |

### `ref.Region`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_region` | int | non | PK FK → `nan` | identité |
| `code` | char(3) | non | FK → `nan` |  |
| `nom` | nvarchar(100) | non | FK → `nan` |  |
| `population` | int | oui | FK → `nan` |  |

## Schéma `secu` — Sécurité

### `secu.Utilisateur_Region`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `nom_utilisateur` | sysname | non | PK FK → `nan` |  |
| `id_region` | int | non | PK FK → `ref.Region.id_region` |  |

## Schéma `test` — Tests

### `test.Resultat`

| Colonne | Type | Null | Clé | Particularité |
|---|---|---|---|---|
| `id_resultat` | bigint | non | PK FK → `nan` | identité |
| `id_lot` | uniqueidentifier | non | FK → `nan` |  |
| `test` | sysname | non | FK → `nan` |  |
| `statut` | varchar(6) | non | FK → `nan` |  |
| `message` | nvarchar(2000) | oui | FK → `nan` |  |
| `duree_ms` | int | non | FK → `nan` |  |
| `date_execution` | datetime2 | non | FK → `nan` |  |

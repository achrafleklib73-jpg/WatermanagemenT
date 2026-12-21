# Modèle de données — SIGIE

_Généré automatiquement depuis la base le 20/12/2026 à 18:27 par `outils/generer_docs.py` — ne pas modifier à la main._

Un diagramme par domaine (schéma). Les tables d'autres domaines référencées apparaissent sans attributs.

## Référentiels (`ref`)

```mermaid
erDiagram
    ref_Calendrier {
        date date_jour PK
        smallint annee FK
        tinyint mois FK
        tinyint jour_semaine FK
        bit est_weekend FK
        bit est_ferie FK
        nvarchar libelle_ferie FK
        bit est_ramadan FK
        varchar saison FK
    }
    ref_Coefficient_Cultural {
        varchar culture PK
        tinyint mois PK
        decimal kc FK
    }
    ref_Normale_Pluie {
        int id_region PK
        tinyint mois PK
        decimal pluie_normale_mm FK
    }
    ref_Parametre {
        varchar cle PK
        decimal valeur FK
        nvarchar unite FK
        nvarchar description FK
    }
    ref_Region {
        int id_region PK
        char code FK
        nvarchar nom FK
        int population FK
    }
    ref_Region ||--o{ ref_Normale_Pluie : "id_region"
```

## Ressources en eau (`hydro`)

```mermaid
erDiagram
    hydro_Barrage {
        int id_barrage PK
        nvarchar nom FK
        int id_region FK
        int id_montagne FK
        nvarchar oued FK
        smallint annee_mise_service FK
        decimal capacite_mm3 FK
        decimal volume_actuel_mm3 FK
        decimal surface_bassin_km2 FK
        decimal coef_ruissellement FK
        decimal seuil_alerte_pct FK
        decimal seuil_critique_pct FK
        decimal capacite_initiale_mm3 FK
        decimal taux_envasement_pct_an FK
        decimal taux_pct FK
    }
    hydro_Courbe_Gestion {
        int id_barrage PK
        tinyint mois PK
        decimal taux_cible_pct FK
    }
    hydro_Enneigement {
        bigint id_mesure PK
        int id_montagne FK
        date date_mesure FK
        decimal epaisseur_cm FK
        decimal surface_enneigee_km2 FK
        decimal temperature_c FK
    }
    hydro_Liaison_Transfert {
        int id_liaison PK
        int id_barrage_source FK
        int id_barrage_cible FK
        decimal capacite_mm3_jour FK
        decimal energie_kwh_m3 FK
        nvarchar libelle FK
    }
    hydro_Mesure_Barrage {
        bigint id_mesure PK
        int id_barrage FK
        date date_mesure FK
        decimal volume_mm3 FK
        decimal apport_mm3 FK
        decimal lacher_mm3 FK
        decimal evaporation_mm3 FK
        decimal deversement_mm3 FK
    }
    hydro_Mesure_Nappe {
        bigint id_mesure PK
        int id_nappe FK
        date date_mesure FK
        decimal profondeur_m FK
        decimal prelevement_m3 FK
        decimal recharge_m3 FK
    }
    hydro_Montagne {
        int id_montagne PK
        nvarchar nom FK
        int id_region FK
        int altitude_max_m FK
        decimal surface_bassin_km2 FK
    }
    hydro_Nappe {
        int id_nappe PK
        nvarchar nom FK
        int id_region FK
        decimal superficie_km2 FK
        decimal porosite_efficace FK
        decimal coef_infiltration FK
        decimal profondeur_actuelle_m FK
        decimal profondeur_critique_m FK
    }
    hydro_Pluviometrie {
        bigint id_mesure PK
        int id_station FK
        date date_mesure FK
        decimal pluie_mm FK
        decimal temperature_c FK
    }
    hydro_Station_Meteo {
        int id_station PK
        nvarchar nom FK
        int id_region FK
        int altitude_m FK
        decimal latitude FK
        decimal longitude FK
    }
    hydro_Montagne ||--o{ hydro_Barrage : "id_montagne"
    ref_Region ||--o{ hydro_Barrage : "id_region"
    hydro_Barrage ||--o{ hydro_Courbe_Gestion : "id_barrage"
    hydro_Montagne ||--o{ hydro_Enneigement : "id_montagne"
    hydro_Barrage ||--o{ hydro_Liaison_Transfert : "id_barrage_source"
    hydro_Barrage ||--o{ hydro_Liaison_Transfert : "id_barrage_cible"
    hydro_Barrage ||--o{ hydro_Mesure_Barrage : "id_barrage"
    hydro_Nappe ||--o{ hydro_Mesure_Nappe : "id_nappe"
    ref_Region ||--o{ hydro_Montagne : "id_region"
    ref_Region ||--o{ hydro_Nappe : "id_region"
    hydro_Station_Meteo ||--o{ hydro_Pluviometrie : "id_station"
    ref_Region ||--o{ hydro_Station_Meteo : "id_region"
```

## Distribution (`distrib`)

```mermaid
erDiagram
    distrib_Abonne {
        int id_abonne PK
        char numero_contrat FK
        nvarchar nom_complet FK
        varchar cin FK
        varchar telephone FK
        varchar email FK
        int id_secteur FK
        varchar type_abonne FK
        tinyint taille_foyer FK
        date date_abonnement FK
        bit actif FK
    }
    distrib_Alimente {
        bigint graph_id_627D4637E3FC432CA6B62A777F4BA082 FK
        nvarchar $edge_id_8C9CC1F5EEBC4363858B0B62F05EA631 FK
        int from_obj_id_4188A65D9A0A4E1F9B659C6FD32B91AB FK
        bigint from_id_185E703BEA0743B8A7B446827792D6E8 FK
        nvarchar $from_id_1359A375E4BB4958A3EB1CA917A70F55 FK
        int to_obj_id_EA279006FC6A4F13B41F7A97D0AF0FD0 FK
        bigint to_id_A3D8BB4EC9DC440184F216F6E6AFCB2B FK
        nvarchar $to_id_1E1F7458BF664D08ABAB8023A8F9C6CB FK
        decimal capacite_m3_jour FK
    }
    distrib_Anomalie_Compteur {
        int id_anomalie PK
        int id_abonne FK
        varchar type_anomalie FK
        date debut FK
    }
    distrib_Barrage_Zone {
        int id_barrage PK
        int id_zone PK
        decimal part_pct FK
    }
    distrib_Consommation_Quotidienne {
        bigint id_conso PK
        int id_zone FK
        date date_conso FK
        decimal volume_m3 FK
    }
    distrib_Evenement_Fuite {
        int id_fuite PK
        int id_secteur FK
        date date_debut FK
        date date_fin FK
        decimal debit_m3h FK
        varchar origine FK
    }
    distrib_Facture {
        bigint id_facture PK
        int id_abonne FK
        date periode FK
        decimal conso_m3 FK
        decimal montant_dh FK
        date date_emission FK
        varchar statut FK
    }
    distrib_Liaison_Hydraulique {
        int id_amont PK
        int id_aval PK
        decimal capacite_m3_jour FK
    }
    distrib_Mesure_Secteur {
        bigint id_mesure PK
        int id_secteur FK
        date date_mesure FK
        decimal volume_injecte_m3 FK
        decimal volume_facture_m3 FK
        decimal debit_nocturne_min_m3h FK
        decimal pression_moy_bar FK
        decimal volume_non_facture_m3 FK
    }
    distrib_Nappe_Zone {
        int id_nappe PK
        int id_zone PK
        decimal part_pct FK
    }
    distrib_NoeudHydraulique {
        bigint graph_id_B03471116EA14A78B3D75883C36F677D FK
        nvarchar $node_id_BA0BFD3567074CD2B79647F1B45CFF71 FK
        int id_ouvrage PK
        varchar code FK
        nvarchar nom FK
        varchar type_ouvrage FK
        int population FK
    }
    distrib_Ouvrage {
        int id_ouvrage PK
        varchar code FK
        nvarchar nom FK
        varchar type_ouvrage FK
        int id_region FK
        int population_desservie FK
        bit en_service FK
    }
    distrib_Secteur_Reseau {
        int id_secteur PK
        varchar code FK
        nvarchar nom FK
        int id_zone FK
        decimal part_zone_pct FK
        decimal longueur_reseau_km FK
        decimal taux_pertes_base FK
        decimal mnf_ref_m3h FK
        decimal pression_ref_bar FK
        int nb_branchements FK
    }
    distrib_Tranche_Tarifaire {
        int id_tranche PK
        varchar type_abonne FK
        decimal borne_inf_m3 FK
        decimal borne_sup_m3 FK
        decimal prix_m3_dh FK
        nvarchar libelle FK
        datetime2 valide_depuis FK
        datetime2 valide_jusqua FK
    }
    distrib_Zone_Consommation {
        int id_zone PK
        nvarchar nom FK
        int id_region FK
        varchar type_zone FK
        int population FK
        decimal besoin_ref_m3_jour FK
        decimal coef_restriction FK
        int surface_irriguee_ha FK
        varchar culture_principale FK
        decimal efficience_irrigation FK
        datetime2 valide_depuis FK
        datetime2 valide_jusqua FK
    }
    distrib_Secteur_Reseau ||--o{ distrib_Abonne : "id_secteur"
    distrib_Abonne ||--o{ distrib_Anomalie_Compteur : "id_abonne"
    distrib_Zone_Consommation ||--o{ distrib_Barrage_Zone : "id_zone"
    hydro_Barrage ||--o{ distrib_Barrage_Zone : "id_barrage"
    distrib_Zone_Consommation ||--o{ distrib_Consommation_Quotidienne : "id_zone"
    distrib_Secteur_Reseau ||--o{ distrib_Evenement_Fuite : "id_secteur"
    distrib_Abonne ||--o{ distrib_Facture : "id_abonne"
    distrib_Ouvrage ||--o{ distrib_Liaison_Hydraulique : "id_amont"
    distrib_Ouvrage ||--o{ distrib_Liaison_Hydraulique : "id_aval"
    distrib_Secteur_Reseau ||--o{ distrib_Mesure_Secteur : "id_secteur"
    distrib_Zone_Consommation ||--o{ distrib_Nappe_Zone : "id_zone"
    hydro_Nappe ||--o{ distrib_Nappe_Zone : "id_nappe"
    ref_Region ||--o{ distrib_Ouvrage : "id_region"
    distrib_Zone_Consommation ||--o{ distrib_Secteur_Reseau : "id_zone"
    ref_Region ||--o{ distrib_Zone_Consommation : "id_region"
```

## Eau de mer (`mer`)

```mermaid
erDiagram
    mer_Production_Dessalement {
        bigint id_prod PK
        int id_station_dess FK
        date date_prod FK
        decimal volume_m3 FK
        varchar statut FK
    }
    mer_Station_Dessalement {
        int id_station_dess PK
        nvarchar nom FK
        int id_region FK
        varchar technologie FK
        decimal capacite_m3_jour FK
        decimal cout_m3_dh FK
        decimal energie_kwh_m3 FK
        decimal part_renouvelable_pct FK
    }
    mer_Station_Dessalement ||--o{ mer_Production_Dessalement : "id_station_dess"
    ref_Region ||--o{ mer_Station_Dessalement : "id_region"
```

## Qualité de l'eau (`qualite`)

```mermaid
erDiagram
    qualite_Analyse {
        bigint id_analyse PK
        int id_point FK
        date date_prelevement FK
        decimal ph FK
        decimal turbidite_ntu FK
        decimal chlore_mgl FK
        decimal nitrates_mgl FK
        decimal conductivite_uscm FK
        decimal temperature_c FK
        int coliformes_ufc FK
        varchar statut FK
        nvarchar non_conformites FK
    }
    qualite_Norme {
        varchar parametre PK
        nvarchar libelle FK
        nvarchar unite FK
        decimal valeur_min FK
        decimal valeur_max FK
        varchar gravite FK
    }
    qualite_Point_Controle {
        int id_point PK
        varchar code FK
        nvarchar nom FK
        varchar type_point FK
        int id_region FK
        int id_secteur FK
    }
    qualite_Point_Controle ||--o{ qualite_Analyse : "id_point"
    ref_Region ||--o{ qualite_Point_Controle : "id_region"
    distrib_Secteur_Reseau ||--o{ qualite_Point_Controle : "id_secteur"
```

## Assainissement (`assain`)

```mermaid
erDiagram
    assain_Station_Epuration {
        int id_step PK
        nvarchar nom FK
        int id_zone FK
        decimal capacite_m3_jour FK
        varchar niveau_traitement FK
        nvarchar usage_reutilisation FK
    }
    assain_Traitement_STEP {
        bigint id_traitement PK
        int id_step FK
        date date_traitement FK
        decimal volume_entrant_m3 FK
        decimal volume_traite_m3 FK
        decimal volume_reutilise_m3 FK
        decimal dbo5_sortie_mgl FK
    }
    distrib_Zone_Consommation ||--o{ assain_Station_Epuration : "id_zone"
    assain_Station_Epuration ||--o{ assain_Traitement_STEP : "id_step"
```

## Pilotage et décision (`pilotage`)

```mermaid
erDiagram
    pilotage_Abonnement_Alerte {
        int id_abonnement PK
        nvarchar destinataire FK
        varchar canal FK
        int id_region FK
        varchar categorie FK
        varchar niveau_min FK
        bit actif FK
    }
    pilotage_Affectation {
        bigint id_affectation PK
        date date_affectation FK
        bigint id_intervention FK
        int id_equipe FK
        int ordre_passage FK
        decimal heures FK
        decimal valeur_dh FK
    }
    pilotage_Alerte {
        bigint id_alerte PK
        datetime2 date_alerte FK
        date date_concernee FK
        varchar categorie FK
        varchar niveau FK
        int id_region FK
        int id_barrage FK
        int id_zone FK
        int id_secteur FK
        int id_nappe FK
        int id_point FK
        nvarchar message FK
        bit traitee FK
    }
    pilotage_Allocation_Eau {
        bigint id_allocation PK
        int id_barrage FK
        int id_zone FK
        date date_allocation FK
        decimal volume_m3 FK
        datetime2 date_saisie FK
        nvarchar saisi_par FK
    }
    pilotage_Equipe {
        int id_equipe PK
        nvarchar nom FK
        int id_region FK
        decimal heures_jour FK
    }
    pilotage_Intervention {
        bigint id_intervention PK
        varchar type_intervention FK
        tinyint priorite FK
        varchar statut FK
        int id_region FK
        int id_secteur FK
        int id_point FK
        bigint id_alerte FK
        int id_abonne FK
        nvarchar description FK
        decimal volume_perdu_estime_m3 FK
        datetime2 date_ouverture FK
        datetime2 date_cloture FK
        nvarchar rapport_cloture FK
    }
    pilotage_KPI_Journalier {
        bigint id_kpi PK
        date date_kpi FK
        varchar code_kpi FK
        varchar perimetre FK
        decimal valeur FK
        nvarchar unite FK
    }
    pilotage_Notification {
        bigint id_notification PK
        bigint id_alerte FK
        int id_abonnement FK
        varchar statut FK
        tinyint tentatives FK
        datetime2 date_creation FK
        datetime2 date_envoi FK
    }
    pilotage_Plan_Transfert {
        bigint id_plan PK
        date date_plan FK
        int id_liaison FK
        decimal volume_mm3 FK
        int nb_jours FK
        decimal energie_mwh FK
        varchar statut FK
        nvarchar justification FK
    }
    pilotage_Scenario {
        int id_scenario PK
        nvarchar nom FK
        nvarchar parametres FK
        datetime2 date_execution FK
        int duree_ms FK
        nvarchar execute_par FK
    }
    pilotage_Scenario_MonteCarlo {
        int id_scenario PK
        int id_barrage PK
        int nb_tirages FK
        decimal prob_sous_critique_pct FK
        decimal taux_final_p10 FK
        decimal taux_final_p50 FK
        decimal taux_final_p90 FK
        decimal jours_critiques_moyens FK
    }
    pilotage_Scenario_Resultat {
        int id_scenario PK
        int id_barrage PK
        decimal volume_initial_mm3 FK
        decimal volume_final_mm3 FK
        decimal taux_final_pct FK
        decimal taux_min_pct FK
        int jours_sous_critique FK
        date date_seuil_critique FK
    }
    ref_Region ||--o{ pilotage_Abonnement_Alerte : "id_region"
    pilotage_Equipe ||--o{ pilotage_Affectation : "id_equipe"
    pilotage_Intervention ||--o{ pilotage_Affectation : "id_intervention"
    distrib_Zone_Consommation ||--o{ pilotage_Alerte : "id_zone"
    distrib_Secteur_Reseau ||--o{ pilotage_Alerte : "id_secteur"
    hydro_Nappe ||--o{ pilotage_Alerte : "id_nappe"
    ref_Region ||--o{ pilotage_Alerte : "id_region"
    qualite_Point_Controle ||--o{ pilotage_Alerte : "id_point"
    hydro_Barrage ||--o{ pilotage_Alerte : "id_barrage"
    hydro_Barrage ||--o{ pilotage_Allocation_Eau : "id_barrage"
    distrib_Zone_Consommation ||--o{ pilotage_Allocation_Eau : "id_zone"
    ref_Region ||--o{ pilotage_Equipe : "id_region"
    ref_Region ||--o{ pilotage_Intervention : "id_region"
    qualite_Point_Controle ||--o{ pilotage_Intervention : "id_point"
    pilotage_Alerte ||--o{ pilotage_Intervention : "id_alerte"
    distrib_Secteur_Reseau ||--o{ pilotage_Intervention : "id_secteur"
    distrib_Abonne ||--o{ pilotage_Intervention : "id_abonne"
    pilotage_Abonnement_Alerte ||--o{ pilotage_Notification : "id_abonnement"
    pilotage_Alerte ||--o{ pilotage_Notification : "id_alerte"
    hydro_Liaison_Transfert ||--o{ pilotage_Plan_Transfert : "id_liaison"
    hydro_Barrage ||--o{ pilotage_Scenario_MonteCarlo : "id_barrage"
    pilotage_Scenario ||--o{ pilotage_Scenario_MonteCarlo : "id_scenario"
    pilotage_Scenario ||--o{ pilotage_Scenario_Resultat : "id_scenario"
    hydro_Barrage ||--o{ pilotage_Scenario_Resultat : "id_barrage"
```

## Intelligence artificielle (`ia`)

```mermaid
erDiagram
    ia_Entrainement {
        int id_entrainement PK
        int id_modele FK
        datetime2 date_entrainement FK
        decimal duree_s FK
        int nb_epoques FK
        int nb_app FK
        int nb_test FK
        nvarchar hyperparametres FK
        nvarchar metriques FK
        nvarchar fichier_modele FK
        bit en_production FK
    }
    ia_Modele {
        int id_modele PK
        varchar code FK
        nvarchar tache FK
        nvarchar architecture FK
        varchar type_probleme FK
    }
    ia_Prevision {
        bigint id_prevision PK
        varchar type_prevision FK
        int id_objet FK
        date date_cible FK
        decimal valeur FK
        decimal borne_basse FK
        decimal borne_haute FK
        int id_entrainement FK
        datetime2 date_generation FK
    }
    ia_Score_Abonne {
        bigint id_score PK
        int id_abonne FK
        decimal score FK
        decimal seuil FK
        bit est_suspect FK
        tinyint segment FK
        varchar anomalie_probable FK
        decimal perte_estimee_dh FK
        int id_entrainement FK
    }
    ia_Score_Anomalie {
        bigint id_score PK
        int id_secteur FK
        date date_mesure FK
        decimal score FK
        decimal seuil FK
        bit est_anomalie FK
        int id_entrainement FK
        bit traite FK
    }
    ia_Modele ||--o{ ia_Entrainement : "id_modele"
    ia_Entrainement ||--o{ ia_Prevision : "id_entrainement"
    distrib_Abonne ||--o{ ia_Score_Abonne : "id_abonne"
    ia_Entrainement ||--o{ ia_Score_Abonne : "id_entrainement"
    distrib_Secteur_Reseau ||--o{ ia_Score_Anomalie : "id_secteur"
    ia_Entrainement ||--o{ ia_Score_Anomalie : "id_entrainement"
```

## Audit (`audit`)

```mermaid
erDiagram
    audit_Etape_Traitement {
        int ordre PK
        nvarchar libelle FK
        nvarchar commande FK
        bit active FK
    }
    audit_Execution_Traitement {
        bigint id_execution PK
        uniqueidentifier id_lot FK
        nvarchar etape FK
        datetime2 debut FK
        datetime2 fin FK
        int duree_ms FK
        varchar statut FK
        nvarchar message FK
    }
    audit_Journal_DDL {
        bigint id_ddl PK
        datetime2 date_ddl FK
        nvarchar utilisateur FK
        nvarchar evenement FK
        nvarchar objet FK
        nvarchar commande FK
    }
    audit_Journal_Erreur {
        bigint id_erreur PK
        datetime2 date_erreur FK
        nvarchar utilisateur FK
        nvarchar objet FK
        int numero FK
        int severite FK
        int ligne FK
        nvarchar message FK
        nvarchar contexte FK
    }
    audit_Journal_Operation {
        bigint id_journal PK
        datetime2 date_op FK
        nvarchar utilisateur FK
        varchar operation FK
        nvarchar details FK
    }
```

## Sécurité (`secu`)

```mermaid
erDiagram
    secu_Utilisateur_Region {
        sysname nom_utilisateur PK
        int id_region PK
    }
    ref_Region ||--o{ secu_Utilisateur_Region : "id_region"
```

## Tests (`test`)

```mermaid
erDiagram
    test_Resultat {
        bigint id_resultat PK
        uniqueidentifier id_lot FK
        sysname test FK
        varchar statut FK
        nvarchar message FK
        int duree_ms FK
        datetime2 date_execution FK
    }
```

# Modèle de données — SIGIE-Q (partie 5)

_Généré automatiquement depuis la base le 21/12/2026 à 17:13 par `outils/generer_docs.py` — ne pas modifier à la main._

Un diagramme par domaine (schéma). Les tables d'autres domaines référencées apparaissent sans attributs.

## Référentiels (paramètres, normes, classes) (`ref`)

```mermaid
erDiagram
    ref_Calendrier {
        date date_jour PK
        smallint annee
        tinyint mois
        smallint jour_annee
        tinyint jour_semaine
        varchar saison
        bit campagne_sucriere
        bit periode_fertilisation
    }
    ref_Classe_Qualite {
        tinyint classe PK
        nvarchar libelle
        char couleur
    }
    ref_Grille_Qualite {
        int id_parametre PK
        tinyint classe PK
        float borne
    }
    ref_Norme {
        int id_norme PK
        int id_parametre FK
        varchar usage
        float valeur_min
        float valeur_max
        nvarchar reference
        datetime2 valide_depuis
        datetime2 valide_jusqua
    }
    ref_Parametre {
        varchar code PK
        float valeur
        nvarchar unite
        nvarchar description
    }
    ref_Parametre_Qualite {
        int id_parametre PK
        varchar code
        nvarchar nom
        nvarchar unite
        varchar famille
        char sens_degradation
        bit mesure_sonde
        float limite_quantification
    }
    ref_Parametre_Qualite ||--o{ ref_Grille_Qualite : "id_parametre"
    ref_Classe_Qualite ||--o{ ref_Grille_Qualite : "classe"
    ref_Parametre_Qualite ||--o{ ref_Norme : "id_parametre"
```

## Bassin versant, points de surveillance, sources, graphe (`terrain`)

```mermaid
erDiagram
    terrain_Bassin {
        int id_bassin PK
        nvarchar nom
        nvarchar oued_principal
        int superficie_km2
    }
    terrain_Ecoulement {
        float distance_km
        float temps_transit_h
    }
    terrain_Masse_Eau {
        int id_masse_eau PK
        int id_bassin FK
        varchar code
        nvarchar nom
        varchar type_masse
    }
    terrain_Noeud {
        varchar code
        nvarchar nom
        varchar type_noeud
        int id_objet
    }
    terrain_Point_Surveillance {
        int id_point PK
        varchar code
        nvarchar nom
        varchar type_point
        int id_masse_eau FK
        decimal pk_km
        decimal latitude
        decimal longitude
        bit sonde_continue
        tinyint frequence_labo_j
        int id_station FK
        int id_secteur FK
        bit actif
    }
    terrain_Signature_Source {
        int id_source PK
        int id_parametre PK
        float apport
    }
    terrain_Source_Pollution {
        int id_source PK
        varchar code
        nvarchar nom
        varchar type_source
        nvarchar activite
        int id_masse_eau FK
        decimal pk_km
        decimal latitude
        decimal longitude
        int debit_rejet_m3j
        bit autorisee
        nvarchar contact_exploitant
    }
    terrain_Bassin ||--o{ terrain_Masse_Eau : "id_bassin"
    terrain_Masse_Eau ||--o{ terrain_Point_Surveillance : "id_masse_eau"
    reseau_Secteur ||--o{ terrain_Point_Surveillance : "id_secteur"
    traitement_Station ||--o{ terrain_Point_Surveillance : "id_station"
    terrain_Source_Pollution ||--o{ terrain_Signature_Source : "id_source"
    ref_Parametre_Qualite ||--o{ terrain_Signature_Source : "id_parametre"
    terrain_Masse_Eau ||--o{ terrain_Source_Pollution : "id_masse_eau"
```

## Mesures (sondes, laboratoire, météo) (`mesure`)

```mermaid
erDiagram
    mesure_Evenement_Simule {
        int id_evenement PK
        int id_source FK
        varchar type_evenement
        date date_debut
        tinyint duree_j
        float intensite
        nvarchar description
    }
    mesure_Mesure_Sonde {
        int id_point PK
        date date_mesure PK
        decimal temperature_c
        decimal ph
        decimal conductivite_us
        decimal turbidite_ntu
        decimal oxygene_mg_l
        decimal nitrates_mg_l
        decimal ammonium_mg_l
        decimal cot_mg_l
        decimal chlorophylle_ug_l
        decimal phycocyanine_ug_l
        varchar statut_donnee
    }
    mesure_Meteo {
        date date_jour PK
        decimal pluie_mm
        decimal temperature_air_c
        decimal ensoleillement_h
    }
    mesure_Prelevement {
        int id_prelevement PK
        int id_point FK
        date date_prelevement
        nvarchar laboratoire
        nvarchar preleveur
        varchar statut
        date date_resultat
    }
    mesure_Resultat_Analyse {
        int id_prelevement PK
        int id_parametre PK
        float valeur
        bit sous_lq
        bit est_conforme
        tinyint classe_qualite
    }
    terrain_Source_Pollution ||--o{ mesure_Evenement_Simule : "id_source"
    terrain_Point_Surveillance ||--o{ mesure_Mesure_Sonde : "id_point"
    terrain_Point_Surveillance ||--o{ mesure_Prelevement : "id_point"
    mesure_Prelevement ||--o{ mesure_Resultat_Analyse : "id_prelevement"
    ref_Parametre_Qualite ||--o{ mesure_Resultat_Analyse : "id_parametre"
```

## Station de traitement (5.2) (`traitement`)

```mermaid
erDiagram
    traitement_Equipement {
        int id_equipement PK
        int id_station FK
        varchar code
        nvarchar nom
        varchar type_equipement
        smallint annee_mise_service
        decimal seuil_vibration_mm_s
    }
    traitement_Etape_Filiere {
        int id_etape PK
        int id_station FK
        tinyint ordre
        nvarchar nom
        nvarchar role
    }
    traitement_Exploitation {
        int id_exploitation PK
        int id_station FK
        date date_exploitation
        int volume_produit_m3
        decimal turbidite_brute
        decimal ph_brut
        decimal temperature_c
        decimal cot_brut
        decimal ammonium_brut
        decimal nitrates_brut
        decimal phycocyanine_brute
        decimal pesticides_brut_ug_l
        decimal dose_coagulant_mg_l
        decimal dose_cap_mg_l
        decimal dose_chlore_mg_l
        decimal taux_denitratation_pct
        decimal turbidite_traitee
        decimal cot_traite
        decimal chlore_residuel_mg_l
        decimal aluminium_ug_l
        decimal thm_ug_l
        decimal nitrates_traite
        decimal pesticides_traite_ug_l
        smallint ecoli_traite
        int energie_kwh
        decimal cout_reactifs_dh
        varchar mode_pilotage
    }
    traitement_Lot_Production {
        int id_lot PK
        int id_station FK
        date date_production
        int volume_m3
        bit conforme
        nvarchar motif_non_conformite
    }
    traitement_Mesure_Equipement {
        int id_equipement PK
        date date_mesure PK
        decimal vibration_mm_s
        decimal temperature_palier_c
        decimal courant_a
        decimal debit_m3h
        decimal perte_charge_m
        decimal heures_marche
    }
    traitement_Panne {
        int id_panne PK
        int id_equipement FK
        date date_panne
        smallint duree_arret_h
        nvarchar type_panne
        nvarchar description
    }
    traitement_Reactif {
        int id_reactif PK
        varchar code
        nvarchar nom
        nvarchar usage
        decimal cout_dh_kg
    }
    traitement_Recommandation_Dosage {
        int id_recommandation PK
        int id_station FK
        date date_cible
        varchar origine
        decimal dose_coagulant_mg_l
        decimal dose_cap_mg_l
        decimal dose_chlore_mg_l
        decimal taux_denitratation_pct
        decimal turbidite_prevue
        decimal thm_prevu
        decimal chlore_residuel_prevu
        decimal nitrates_prevu
        decimal cout_prevu_dh
        decimal cout_operateur_dh
        int id_entrainement
        varchar statut
    }
    traitement_Station {
        int id_station PK
        varchar code
        nvarchar nom
        varchar type_ressource
        int capacite_m3j
        nvarchar filiere
        smallint mise_en_service
    }
    traitement_Station ||--o{ traitement_Equipement : "id_station"
    traitement_Station ||--o{ traitement_Etape_Filiere : "id_station"
    traitement_Station ||--o{ traitement_Exploitation : "id_station"
    traitement_Station ||--o{ traitement_Lot_Production : "id_station"
    traitement_Equipement ||--o{ traitement_Mesure_Equipement : "id_equipement"
    traitement_Equipement ||--o{ traitement_Panne : "id_equipement"
    traitement_Station ||--o{ traitement_Recommandation_Dosage : "id_station"
```

## Réservoirs, secteurs, réseau (`reseau`)

```mermaid
erDiagram
    reseau_Alimentation {
        int id_station PK
        int id_reservoir PK
        decimal part_pct
    }
    reseau_Mesure_Reseau {
        int id_secteur PK
        date date_mesure PK
        decimal chlore_residuel_mg_l
        decimal turbidite_ntu
        smallint plaintes_gout_odeur
    }
    reseau_Reservoir {
        int id_reservoir PK
        varchar code
        nvarchar nom
        int capacite_m3
        decimal temps_sejour_h
    }
    reseau_Secteur {
        int id_secteur PK
        varchar code
        nvarchar nom
        int population
        int id_reservoir FK
    }
    traitement_Station ||--o{ reseau_Alimentation : "id_station"
    reseau_Reservoir ||--o{ reseau_Alimentation : "id_reservoir"
    reseau_Secteur ||--o{ reseau_Mesure_Reseau : "id_secteur"
    reseau_Reservoir ||--o{ reseau_Secteur : "id_reservoir"
```

## Alertes, incidents, interventions (`pilotage`)

```mermaid
erDiagram
    pilotage_Abonnement_Alerte {
        int id_abonnement PK
        nvarchar destinataire
        nvarchar contact
        varchar canal
        varchar categorie
        varchar niveau_min
        int id_station FK
    }
    pilotage_Alerte {
        bigint id_alerte PK
        date date_alerte
        datetime2 horodatage
        varchar categorie
        varchar niveau
        varchar origine
        int id_point FK
        int id_station FK
        int id_equipement FK
        nvarchar message
        bit traitee
    }
    pilotage_Incident {
        int id_incident PK
        date date_detection
        int id_point_detection FK
        varchar origine_detection
        float score
        nvarchar signature_observee
        int id_source_presumee FK
        varchar methode_tracage
        float confiance
        varchar statut
        int id_evenement_reel FK
    }
    pilotage_Intervention {
        int id_intervention PK
        varchar type_intervention
        nvarchar objet
        tinyint priorite
        bigint id_alerte FK
        int id_incident FK
        int id_point FK
        int id_station FK
        int id_equipement FK
        date date_ouverture
        date date_cloture
        varchar statut
    }
    pilotage_Notification {
        bigint id_notification PK
        bigint id_alerte FK
        int id_abonnement FK
        varchar statut
        datetime2 date_creation
        datetime2 date_envoi
    }
    pilotage_Prevision_Propagation {
        int id_incident PK
        int id_point PK
        date date_arrivee_prevue
        decimal attenuation
    }
    traitement_Station ||--o{ pilotage_Abonnement_Alerte : "id_station"
    traitement_Station ||--o{ pilotage_Alerte : "id_station"
    traitement_Equipement ||--o{ pilotage_Alerte : "id_equipement"
    terrain_Point_Surveillance ||--o{ pilotage_Alerte : "id_point"
    terrain_Point_Surveillance ||--o{ pilotage_Incident : "id_point_detection"
    terrain_Source_Pollution ||--o{ pilotage_Incident : "id_source_presumee"
    mesure_Evenement_Simule ||--o{ pilotage_Incident : "id_evenement_reel"
    traitement_Equipement ||--o{ pilotage_Intervention : "id_equipement"
    terrain_Point_Surveillance ||--o{ pilotage_Intervention : "id_point"
    pilotage_Alerte ||--o{ pilotage_Intervention : "id_alerte"
    traitement_Station ||--o{ pilotage_Intervention : "id_station"
    pilotage_Incident ||--o{ pilotage_Intervention : "id_incident"
    pilotage_Alerte ||--o{ pilotage_Notification : "id_alerte"
    pilotage_Abonnement_Alerte ||--o{ pilotage_Notification : "id_abonnement"
    terrain_Point_Surveillance ||--o{ pilotage_Prevision_Propagation : "id_point"
    pilotage_Incident ||--o{ pilotage_Prevision_Propagation : "id_incident"
```

## Intelligence artificielle (`ia`)

```mermaid
erDiagram
    ia_Entrainement {
        int id_entrainement PK
        int id_modele FK
        datetime2 date_entrainement
        decimal duree_s
        int nb_epoques
        int nb_app
        int nb_test
        nvarchar hyperparametres
        nvarchar metriques
        nvarchar fichier_modele
        bit en_production
    }
    ia_Modele {
        int id_modele PK
        varchar code
        nvarchar nom
        nvarchar architecture
        char sous_partie
        nvarchar tache
        varchar type_probleme
    }
    ia_Prevision {
        bigint id_prevision PK
        int id_entrainement FK
        varchar type_prevision
        int id_point FK
        date date_generation
        date date_cible
        tinyint horizon_j
        float valeur
        float borne_basse
        float borne_haute
    }
    ia_Score_Anomalie {
        bigint id_score PK
        int id_entrainement FK
        varchar type_objet
        int id_objet
        date date_score
        float score
        float seuil
        bit est_anomalie
        nvarchar detail
    }
    ia_Tracage {
        bigint id_tracage PK
        int id_entrainement FK
        int id_point FK
        date date_detection
        int id_source FK
        float probabilite
        tinyint rang
    }
    ia_Modele ||--o{ ia_Entrainement : "id_modele"
    ia_Entrainement ||--o{ ia_Prevision : "id_entrainement"
    terrain_Point_Surveillance ||--o{ ia_Prevision : "id_point"
    ia_Entrainement ||--o{ ia_Score_Anomalie : "id_entrainement"
    ia_Entrainement ||--o{ ia_Tracage : "id_entrainement"
    terrain_Source_Pollution ||--o{ ia_Tracage : "id_source"
    terrain_Point_Surveillance ||--o{ ia_Tracage : "id_point"
```

## Audit (`audit`)

```mermaid
erDiagram
    audit_Etape_Traitement {
        int id_etape PK
        int id_execution FK
        tinyint ordre
        nvarchar etape
        varchar statut
        int duree_ms
        int lignes
        nvarchar message
    }
    audit_Execution_Traitement {
        int id_execution PK
        date date_cible
        datetime2 debut
        datetime2 fin
        varchar statut
        nvarchar message
    }
    audit_Journal_DDL {
        int id_ddl PK
        datetime2 horodatage
        sysname utilisateur
        nvarchar evenement
        nvarchar objet
        nvarchar commande
    }
    audit_Journal_Erreur {
        int id_erreur PK
        datetime2 horodatage
        sysname utilisateur
        sysname procedure_
        int numero
        nvarchar message
    }
    audit_Journal_Operation {
        bigint id_operation PK
        datetime2 horodatage
        sysname utilisateur
        varchar operation
        nvarchar objet
        nvarchar detail
    }
    audit_Execution_Traitement ||--o{ audit_Etape_Traitement : "id_execution"
```

## Sécurité (`secu`)

```mermaid
erDiagram
    secu_Utilisateur_Station {
        sysname nom_utilisateur PK
        int id_station PK
    }
    traitement_Station ||--o{ secu_Utilisateur_Station : "id_station"
```

## Tests (`test`)

```mermaid
erDiagram
    test_Resultat {
        int id_test PK
        nvarchar groupe
        nvarchar test
        varchar statut
        nvarchar detail
        datetime2 horodatage
    }
```

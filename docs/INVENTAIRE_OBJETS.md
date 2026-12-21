# Inventaire des objets programmables — SIGIE-Q (partie 5)

_Généré automatiquement depuis la base le 21/12/2026 à 17:13 par `outils/generer_docs.py` — ne pas modifier à la main._

| Type | Nombre |
|---|---|
| Fonctions table (inline) | 6 |
| Fonctions scalaires | 8 |
| Procédures stockées | 47 |
| Triggers | 7 |
| Vues | 14 |

## Fonctions scalaires (8)

| Objet | Rôle |
|---|---|
| `mesure.fn_ClasseQualite` | Classe de qualité (1 = excellente ... 5 = très mauvaise) selon la grille du paramètre. |
| `mesure.fn_EstConforme` | Conformité d'une valeur à la norme d'un usage (1 si aucune norme ne s'applique). |
| `ref.fn_Alea` |  |
| `ref.fn_Gauss` |  |
| `ref.fn_Parametre` |  |
| `reseau.fn_ChloreApresSejour` | Chlore résiduel après @temps_h heures de séjour (cinétique d'ordre 1, correction de température). |
| `terrain.fn_Attenuation` | Part d'une perturbation qui atteint un point situé à @distance_km en aval. |
| `terrain.fn_UsagePoint` | Usage réglementaire d'un point : eau distribuée (sorties de station, réseau) ou ressource. |

## Fonctions table (inline) (6)

| Objet | Rôle |
|---|---|
| `mesure.fn_IndiceCCME` |  |
| `secu.fn_PerimetreStation` |  |
| `terrain.fn_PropagationDepuis` | Points atteints par une pollution partie du PK @pk_origine à la date @date_origine. |
| `terrain.fn_TracerParEmpreinte` |  |
| `traitement.fn_ModeleProcede` |  |
| `traitement.fn_Violations` |  |

## Vues (14)

| Objet | Rôle |
|---|---|
| `ia.v_Erreur_Previsions` | Prévisions confrontées aux mesures observées a posteriori. |
| `ia.v_Performance_Modeles` | Dernier entraînement de chaque modèle avec ses métriques principales (JSON). |
| `mesure.v_Compteur_Conformite` |  |
| `mesure.v_Conformite_Mensuelle` | Conformité mensuelle par type de point et famille de paramètres. |
| `mesure.v_Resultats` | Résultats de laboratoire en format long, avec norme applicable et classe. |
| `mesure.v_Sonde_Nettoyee` |  |
| `pilotage.v_Alertes_Actives` |  |
| `pilotage.v_Incidents` | Incidents de pollution avec la source présumée et, pour l'évaluation, l'événement réel associé. |
| `pilotage.v_Performance_Detection` | Performance de la détection sur les événements simulés (vérité terrain connue). |
| `reseau.v_Qualite_Secteur` | Qualité par secteur : chlore mesuré au robinet comparé au chlore attendu après séjour. |
| `terrain.v_Etat_Points` | Dernier état connu de chaque point : sonde du jour, dernière classe de laboratoire, alertes ouvertes. |
| `traitement.v_Bilan_Production` | Bilan journalier de production : volumes, coûts, énergie, conformité aux objectifs internes. |
| `traitement.v_Comparaison_Dosage` |  |
| `traitement.v_Etat_Equipements` | État des équipements : moyenne et tendance de la vibration sur 14 jours, dernier score d'anomalie. |

## Triggers (7)

| Objet | Rôle |
|---|---|
| `mesure.trg_Resultat_Conformite` |  |
| `mesure.trg_Resultat_Protection` |  |
| `mesure.trg_Sonde_Plausibilite` |  |
| `pilotage.trg_Alerte_Notification` |  |
| `pilotage.trg_Incident_Journal` |  |
| `ref.trg_Norme_Journal` |  |
| `traitement.trg_Exploitation_Lot` |  |

## Procédures stockées (47)

| Objet | Rôle |
|---|---|
| `audit.sp_EtatSante` |  |
| `audit.sp_JournaliserErreur` |  |
| `audit.sp_Maintenance` |  |
| `ia.sp_EnregistrerEntrainement` |  |
| `ia.sp_EnregistrerPrevisions` | [{"id_entrainement":1,"type_prevision":"TURBIDITE_CAPTAGE","point":"CAPTAGE-OER","date_generation":"...","date_cible":"...","horizon_j":1,"v |
| `ia.sp_EnregistrerRecommandations` | Recommandations de dosage du modèle de procédé + optimiseur (origine IA). |
| `ia.sp_EnregistrerScoresAnomalie` | [{"id_entrainement":1,"type_objet":"POINT","objet":"OER-AVAL-INDUS","date_score":"...","score":3.1,"seuil":1.0,"est_anomalie":true,"detail": |
| `ia.sp_EnregistrerTracage` | [{"id_entrainement":1,"point":"OER-AVAL-INDUS","date_detection":"...","source":"TANNERIE","probabilite":0.81,"rang":1}] |
| `ia.sp_Export_Equipements` | Capteurs des équipements, avec le nombre de jours avant la prochaine panne (étiquette d'évaluation). |
| `ia.sp_Export_Evenements` | Vérité terrain : pour chaque événement simulé et chaque point aval équipé d'une sonde, la fenêtre de passage. |
| `ia.sp_Export_Exploitation` |  |
| `ia.sp_Export_Labo` | Résultats de laboratoire validés des eaux de surface (format long). |
| `ia.sp_Export_Reference` |  |
| `ia.sp_Export_Signatures` | Empreintes des sources, positions et constantes de propagation (augmentation de données du traçage). |
| `ia.sp_Export_Sondes` | Sondes nettoyées + météo + calendrier (une ligne par point et par jour). |
| `ia.sp_RejouerDetection` | l'historique est « vécu » : alertes anciennes traitées, interventions anciennes clôturées |
| `ia.sp_SurveillerDerive` |  |
| `mesure.sp_EnregistrerPrelevement` |  |
| `mesure.sp_IntegrerMesuresSonde` |  |
| `mesure.sp_RapportQualitePoint` |  |
| `mesure.sp_ValiderPrelevement` |  |
| `mesure.sp_ValiderSondesParLabo` |  |
| `pilotage.sp_AlerterRisqueMicrobio` |  |
| `pilotage.sp_ControlerDonneesCapteurs` |  |
| `pilotage.sp_DetecterDepassements` | l'oxygène se dégrade vers le bas |
| `pilotage.sp_DetecterEutrophisation` |  |
| `pilotage.sp_DetecterPollutions` | 1. IA (si le mode le permet) |
| `pilotage.sp_EnvoyerNotifications` |  |
| `pilotage.sp_EvaluerIncidents` | les interventions liées à une fausse alerte sont closes |
| `pilotage.sp_LeverAlerte` |  |
| `pilotage.sp_SimulerDeversement` | synthèse pour le captage : décision recommandée |
| `pilotage.sp_TraitementQuotidien` |  |
| `reseau.sp_TracerEau` | 1. chemin de l'eau, de la ressource au secteur (graphe) |
| `secu.sp_DemontrerSecurite` |  |
| `terrain.sp_CarteContamination` |  |
| `terrain.sp_EtatTrophique` |  |
| `terrain.sp_SourcesAmont` |  |
| `test.sp_Affirmer` |  |
| `traitement.sp_AnticiperEauBrute` | pollutions en approche (incidents ouverts dont l'arrivée au captage est prévue dans 0 à 3 jours) |
| `traitement.sp_BilanOptimisation` |  |
| `traitement.sp_ControleConformite` | 1. lots de production |
| `traitement.sp_DeciderRecommandation` |  |
| `traitement.sp_EnregistrerExploitation` |  |
| `traitement.sp_IndicateursPerformance` |  |
| `traitement.sp_PlanifierMaintenance` | IA : score de l'autoencodeur au-dessus du seuil |
| `traitement.sp_RecommanderDosageRegle` |  |
| `traitement.sp_SimulerTraitement` |  |

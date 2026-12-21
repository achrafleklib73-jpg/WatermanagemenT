/* =====================================================================================
   SIGIE-Q — Fichier 12 : scénarios de démonstration (soutenance)
   À exécuter scénario par scénario. Les scénarios qui écrivent des données sont dans une
   transaction ANNULÉE à la fin : la base reste propre.
   ===================================================================================== */
SET NOCOUNT ON;
USE QualiteEau;
GO

/* ---------------------------------------------------------------- Scénario 1 (5.1) : crise de pollution
   Les sondes de l'aval industriel envoient un panache salin et organique. Le système détecte,
   identifie la source, prévoit l'arrivée au captage et prévient la station. */
DECLARE @fin DATE = (SELECT MAX(date_mesure) FROM mesure.Mesure_Sonde), @jour DATE, @json NVARCHAR(MAX);
SET @jour = DATEADD(DAY, 1, @fin);
SELECT @json = (
    SELECT s.point AS point, @jour AS [date], s.temperature_c AS temperature,
           s.ph + IIF(s.point = 'OER-AVAL-INDUS', 0.5, 0) AS ph,
           s.conductivite_us + IIF(s.point = 'OER-AVAL-INDUS', 1400, 0) AS conductivite,
           s.turbidite_ntu + IIF(s.point = 'OER-AVAL-INDUS', 9, 0) AS turbidite,
           s.oxygene_mg_l - IIF(s.point = 'OER-AVAL-INDUS', 2, 0) AS oxygene, s.nitrates_mg_l AS nitrates,
           s.ammonium_mg_l + IIF(s.point = 'OER-AVAL-INDUS', 1.8, 0) AS ammonium,
           s.cot_mg_l + IIF(s.point = 'OER-AVAL-INDUS', 7, 0) AS cot, s.chlorophylle_ug_l AS chlorophylle, s.phycocyanine_ug_l AS phycocyanine
    FROM mesure.v_Sonde_Nettoyee s WHERE s.date_mesure = @fin FOR JSON PATH);

BEGIN TRANSACTION;
    EXEC mesure.sp_IntegrerMesuresSonde @json;                        -- arrivée des mesures
    EXEC pilotage.sp_TraitementQuotidien @date = @jour, @afficher = 1; -- traitement de la nuit
    SELECT * FROM pilotage.v_Incidents WHERE date_detection = @jour;  -- incident et source présumée
    SELECT p.code AS point_aval, pp.date_arrivee_prevue, pp.attenuation
    FROM pilotage.Prevision_Propagation pp JOIN pilotage.Incident i ON i.id_incident = pp.id_incident
    JOIN terrain.Point_Surveillance p ON p.id_point = pp.id_point WHERE i.date_detection = @jour ORDER BY pp.date_arrivee_prevue;
    SELECT categorie, niveau, origine, message FROM pilotage.v_Alertes_Actives WHERE date_alerte = @jour ORDER BY gravite DESC;
    SELECT type_intervention, objet, priorite FROM pilotage.Intervention WHERE date_ouverture = @jour;
ROLLBACK;
GO

/* ---------------------------------------------------------------- Scénario 2 (5.1) : exercice « et si »
   Que se passerait-il si la tannerie déversait deux fois sa charge habituelle pendant 2 jours ? */
DECLARE @decision NVARCHAR(100), @jour DATE = (SELECT MAX(date_mesure) FROM mesure.Mesure_Sonde);
EXEC pilotage.sp_SimulerDeversement @code_source = 'TANNERIE', @date = @jour, @intensite = 2.0, @duree_j = 2, @decision = @decision OUTPUT;
GO

/* ---------------------------------------------------------------- Scénario 3 (5.1) : d'où peut venir une pollution ?
   Graphe hydraulique : sources en amont d'un point, chemins et temps de transfert. */
EXEC terrain.sp_SourcesAmont 'CAPTAGE-OER';
GO

/* ---------------------------------------------------------------- Scénario 4 (5.1) : état de la ressource */
DECLARE @fin DATE = (SELECT MAX(date_mesure) FROM mesure.Mesure_Sonde);
DECLARE @debut DATE = DATEADD(MONTH, -12, @fin);
EXEC mesure.sp_RapportQualitePoint 'OER-AVAL-VILLE', @debut, @fin;   -- indice CCME et statistiques
EXEC terrain.sp_CarteContamination 'NO3', @debut, @fin;               -- carte des nitrates
EXEC terrain.sp_CarteContamination 'CR', @debut, @fin;                -- carte du chrome
EXEC terrain.sp_EtatTrophique @debut, @fin;                           -- eutrophisation de la retenue
EXEC mesure.sp_ValiderSondesParLabo @debut, @fin;                     -- validation des sondes par le laboratoire
SELECT * FROM pilotage.v_Performance_Detection;                       -- performance sur les événements simulés
GO

/* ---------------------------------------------------------------- Scénario 5 (5.2) : réglage de la station
   Eau brute d'orage : comparer la consigne habituelle et un réglage plus fin dans le jumeau numérique. */
EXEC traitement.sp_SimulerTraitement @turbidite = 35, @cot = 5, @ammonium = 0.4, @temperature = 16, @pesticides = 0.6, @nitrates = 12,
     @dose_coagulant = 34, @dose_cap = 0, @dose_chlore = 2.6;
EXEC traitement.sp_SimulerTraitement @turbidite = 35, @cot = 5, @ammonium = 0.4, @temperature = 16, @pesticides = 0.6, @nitrates = 12,
     @dose_coagulant = 28, @dose_cap = 15, @dose_chlore = 3.1;
GO

/* ---------------------------------------------------------------- Scénario 6 (5.2) : bilan de l'optimisation */
DECLARE @fin DATE = (SELECT MAX(date_exploitation) FROM traitement.Exploitation);
DECLARE @debut DATE = COALESCE((SELECT MIN(date_cible) FROM traitement.Recommandation_Dosage WHERE origine = 'IA'), DATEADD(DAY, -110, @fin));
EXEC traitement.sp_BilanOptimisation @debut, @fin;       -- opérateur vs règle vs IA, période de test de l'IA
EXEC traitement.sp_IndicateursPerformance @debut, @fin;  -- énergie, réactifs, disponibilité
EXEC traitement.sp_ControleConformite @debut, @fin;      -- conformité réglementaire
BEGIN TRANSACTION;                                       -- l'anticipation lève des alertes : annulées à la fin
    EXEC traitement.sp_AnticiperEauBrute @date = @fin, @afficher = 1;  -- ce que la surveillance prévoit pour la station
ROLLBACK;
GO

/* ---------------------------------------------------------------- Scénario 7 (5.2) : traçabilité jusqu'au robinet */
DECLARE @fin DATE = (SELECT MAX(date_mesure) FROM reseau.Mesure_Reseau);
EXEC reseau.sp_TracerEau 'SECT-C', @fin;
GO

/* ---------------------------------------------------------------- Scénario 8 : maintenance prédictive */
SELECT code, nom, station, vibration_3j, tendance_vibration, temperature_palier, perte_charge, score_ia, seuil_ia, etat
FROM traitement.v_Etat_Equipements ORDER BY etat DESC, code;
SELECT * FROM ia.v_Performance_Modeles;
GO

/* ---------------------------------------------------------------- Scénario 9 : sécurité et exploitation */
EXEC secu.sp_DemontrerSecurite;
SELECT TOP (5) valide_depuis, valide_jusqua, valeur_max, reference
FROM ref.Norme FOR SYSTEM_TIME ALL n JOIN ref.Parametre_Qualite p ON p.id_parametre = n.id_parametre WHERE p.code = 'PFAS';
EXEC audit.sp_EtatSante;
GO

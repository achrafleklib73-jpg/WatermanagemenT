/* =====================================================================================
   SIGIE-Q — Fichier 11 : tests unitaires
   Mini-cadre de test (inspiré de tSQLt) : chaque test modifiant des données s'exécute dans une
   transaction annulée ; le résultat est consigné APRÈS l'annulation. Le déploiement échoue si un
   test est en ECHEC.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE QualiteEau;
GO

IF OBJECT_ID('test.Resultat') IS NOT NULL DROP TABLE test.Resultat;
CREATE TABLE test.Resultat (
    id_test    INT IDENTITY(1,1) PRIMARY KEY,
    groupe     NVARCHAR(40)  NOT NULL,
    test       NVARCHAR(150) NOT NULL,
    statut     VARCHAR(6)    NOT NULL CHECK (statut IN ('SUCCES','ECHEC')),
    detail     NVARCHAR(400) NULL,
    horodatage DATETIME2(0)  NOT NULL DEFAULT SYSDATETIME()
);
GO
CREATE OR ALTER PROCEDURE test.sp_Affirmer
    @groupe NVARCHAR(40), @test NVARCHAR(150), @condition BIT, @detail NVARCHAR(400) = NULL
AS
    INSERT INTO test.Resultat (groupe, test, statut, detail)
    VALUES (@groupe, @test, IIF(COALESCE(@condition, 0) = 1, 'SUCCES', 'ECHEC'), @detail);
GO

/* =====================================================================================
   1. FONCTIONS
   ===================================================================================== */
DECLARE @nh4 INT = (SELECT id_parametre FROM ref.Parametre_Qualite WHERE code = 'NH4'),
        @o2 INT  = (SELECT id_parametre FROM ref.Parametre_Qualite WHERE code = 'O2'),
        @no3 INT = (SELECT id_parametre FROM ref.Parametre_Qualite WHERE code = 'NO3'),
        @temp INT = (SELECT id_parametre FROM ref.Parametre_Qualite WHERE code = 'TEMP');
DECLARE @ok BIT;

SET @ok = IIF(mesure.fn_ClasseQualite(@nh4, 0.05) = 1 AND mesure.fn_ClasseQualite(@nh4, 3) = 4 AND mesure.fn_ClasseQualite(@nh4, 20) = 5, 1, 0);
EXEC test.sp_Affirmer N'Fonctions', N'Classe de qualité : ammonium 0,05 -> 1 ; 3 -> 4 ; 20 -> 5', @ok;

SET @ok = IIF(mesure.fn_ClasseQualite(@o2, 8) = 1 AND mesure.fn_ClasseQualite(@o2, 2) = 4 AND mesure.fn_ClasseQualite(@o2, 0.5) = 5, 1, 0);
EXEC test.sp_Affirmer N'Fonctions', N'Classe de qualité inversée pour l''oxygène (plus bas = pire)', @ok;

SET @ok = IIF(mesure.fn_EstConforme(@no3, 'EAU_POTABLE', 55) = 0 AND mesure.fn_EstConforme(@no3, 'EAU_POTABLE', 45) = 1
              AND mesure.fn_EstConforme(@temp, 'EAU_POTABLE', 30) = 1, 1, 0);
EXEC test.sp_Affirmer N'Fonctions', N'Conformité : nitrates 55 non conforme, 45 conforme, paramètre sans norme conforme', @ok;

SET @ok = IIF(terrain.fn_Attenuation(10, 'PHYSICO_CHIMIQUE', 0) > terrain.fn_Attenuation(100, 'PHYSICO_CHIMIQUE', 0)
              AND terrain.fn_Attenuation(50, 'MICROBIOLOGIQUE', 0) < terrain.fn_Attenuation(50, 'PHYSICO_CHIMIQUE', 0)
              AND ABS(terrain.fn_Attenuation(0, 'PHYSICO_CHIMIQUE', 1) - 0.35) < 1e-9 AND terrain.fn_Attenuation(-5, 'METAL', 0) = 0, 1, 0);
EXEC test.sp_Affirmer N'Fonctions', N'Atténuation : décroît avec la distance, plus rapide pour les bactéries, dilution 0,35 dans la retenue', @ok;

SET @ok = IIF(EXISTS (SELECT 1 FROM terrain.fn_PropagationDepuis(62, '2026-06-01') WHERE code = 'CAPTAGE-OER' AND delai_j BETWEEN 3 AND 3.2)
              AND NOT EXISTS (SELECT 1 FROM terrain.fn_PropagationDepuis(62, '2026-06-01') WHERE code IN ('OER-AMONT','OER-AVAL-VILLE')), 1, 0);
EXEC test.sp_Affirmer N'Fonctions', N'Propagation depuis le PK 62 : captage atteint en ~3,1 jours, points amont exclus', @ok;

DECLARE @indus INT = (SELECT id_point FROM terrain.Point_Surveillance WHERE code = 'OER-AVAL-INDUS'),
        @amont INT = (SELECT id_point FROM terrain.Point_Surveillance WHERE code = 'OER-AMONT');
SET @ok = IIF((SELECT code FROM terrain.fn_TracerParEmpreinte(@indus, N'{"COND":1500,"COT":8,"NH4":2,"O2":-2,"TURB":10,"PH":0.5}') WHERE rang = 1) = 'TANNERIE', 1, 0);
EXEC test.sp_Affirmer N'Fonctions', N'Traçage par empreinte : une empreinte de tannerie désigne la tannerie', @ok;

SET @ok = IIF(NOT EXISTS (SELECT 1 FROM terrain.fn_TracerParEmpreinte(@amont, N'{"COND":1500}')), 1, 0);
EXEC test.sp_Affirmer N'Fonctions', N'Traçage : aucune source candidate en amont du point de référence', @ok;

SET @ok = IIF((SELECT turbidite_traitee FROM traitement.fn_ModeleProcede(30, 4, 0.1, 18, 0.1, 8, 25, 0, 2.5, 0))
            < (SELECT turbidite_traitee FROM traitement.fn_ModeleProcede(30, 4, 0.1, 18, 0.1, 8, 10, 0, 2.5, 0))
          AND (SELECT thm FROM traitement.fn_ModeleProcede(10, 4, 0.1, 18, 0.1, 8, 20, 0, 3.5, 0))
            > (SELECT thm FROM traitement.fn_ModeleProcede(10, 4, 0.1, 18, 0.1, 8, 20, 0, 2.0, 0))
          AND (SELECT pesticides_traite FROM traitement.fn_ModeleProcede(10, 4, 0.1, 18, 1.0, 8, 20, 25, 2.5, 0))
            < (SELECT pesticides_traite FROM traitement.fn_ModeleProcede(10, 4, 0.1, 18, 1.0, 8, 20, 0, 2.5, 0)), 1, 0);
EXEC test.sp_Affirmer N'Fonctions', N'Jumeau numérique : coagulant -> turbidité, chlore -> THM, charbon actif -> pesticides', @ok;

SET @ok = IIF(ABS((SELECT nitrates_traite FROM traitement.fn_ModeleProcede(0.4, 0.8, 0.02, 19, 0.03, 60, 0, 0, 1.4, 50)) - 33) < 0.01, 1, 0);
EXEC test.sp_Affirmer N'Fonctions', N'Jumeau numérique : 50 % du débit sur résine abat 45 % des nitrates (60 -> 33 mg/L)', @ok;

SET @ok = IIF((SELECT nb_violations FROM traitement.fn_Violations(0.3, 0.5, 40, 50, 30, 0.05)) = 0
          AND (SELECT nb_violations FROM traitement.fn_Violations(1.2, 0.05, 120, 250, 60, 0.8)) = 6, 1, 0);
EXEC test.sp_Affirmer N'Fonctions', N'Objectifs de production : 0 violation pour une eau saine, 6 pour une eau dégradée', @ok;

DECLARE @ville INT = (SELECT id_point FROM terrain.Point_Surveillance WHERE code = 'OER-AVAL-VILLE');
SET @ok = IIF((SELECT indice FROM mesure.fn_IndiceCCME(@ville, '2000-01-01', '2100-01-01')) BETWEEN 0 AND 100
          AND (SELECT indice FROM mesure.fn_IndiceCCME(@amont, '2000-01-01', '2100-01-01'))
            > (SELECT indice FROM mesure.fn_IndiceCCME(@ville, '2000-01-01', '2100-01-01')), 1, 0);
EXEC test.sp_Affirmer N'Fonctions', N'Indice CCME borné et meilleur à l''amont qu''à l''aval de la ville', @ok;
GO

/* =====================================================================================
   2. DÉCLENCHEURS
   ===================================================================================== */
DECLARE @ok BIT, @det NVARCHAR(400), @id INT;
DECLARE @sortie INT = (SELECT id_point FROM terrain.Point_Surveillance WHERE code = 'SORTIE-ST-OER');

BEGIN TRANSACTION;
    EXEC mesure.sp_EnregistrerPrelevement 'SORTIE-ST-OER', '2030-01-01', N'Laboratoire de test', NULL,
         N'[{"code":"NO3","valeur":62},{"code":"ECOLI","valeur":0.2},{"code":"TURB","valeur":0.3}]', 1, @id OUTPUT;
    SET @ok = IIF((SELECT est_conforme FROM mesure.v_Resultats WHERE id_prelevement = @id AND parametre = 'NO3') = 0
              AND (SELECT est_conforme FROM mesure.v_Resultats WHERE id_prelevement = @id AND parametre = 'ECOLI') = 1
              AND (SELECT valeur FROM mesure.v_Resultats WHERE id_prelevement = @id AND parametre = 'ECOLI') = 0
              AND EXISTS (SELECT 1 FROM pilotage.Alerte a JOIN pilotage.Notification n ON n.id_alerte = a.id_alerte
                          WHERE a.id_point = @sortie AND a.origine = 'LABO' AND a.niveau = 'Critique' AND a.message LIKE N'Nitrates%'), 1, 0);
ROLLBACK;
EXEC test.sp_Affirmer N'Déclencheurs', N'Résultat non conforme -> conformité calculée, alerte critique et notification ; E. coli non détecté = 0', @ok;

SET @det = NULL;
BEGIN TRY
    DELETE TOP (1) r FROM mesure.Resultat_Analyse r JOIN mesure.Prelevement p ON p.id_prelevement = r.id_prelevement WHERE p.statut = 'VALIDE';
END TRY
BEGIN CATCH SET @det = ERROR_MESSAGE(); END CATCH;
SET @ok = IIF(@det LIKE N'%refusée%', 1, 0);
EXEC test.sp_Affirmer N'Déclencheurs', N'Un résultat validé ne peut pas être supprimé (traçabilité)', @ok, @det;

BEGIN TRANSACTION;
    INSERT INTO mesure.Mesure_Sonde (id_point, date_mesure, temperature_c, ph, conductivite_us, turbidite_ntu, oxygene_mg_l)
    SELECT id_point, '2030-01-01', 15, 13.5, 600, 5, 9 FROM terrain.Point_Surveillance WHERE code = 'OER-AMONT';
    SET @ok = IIF((SELECT s.statut_donnee FROM mesure.Mesure_Sonde s JOIN terrain.Point_Surveillance p ON p.id_point = s.id_point
                   WHERE p.code = 'OER-AMONT' AND s.date_mesure = '2030-01-01') = 'SUSPECTE'
              AND EXISTS (SELECT 1 FROM pilotage.Alerte WHERE date_alerte = '2030-01-01' AND categorie = 'DONNEE_CAPTEUR'), 1, 0);
ROLLBACK;
EXEC test.sp_Affirmer N'Déclencheurs', N'pH de 13,5 sur une sonde -> donnée SUSPECTE et alerte capteur', @ok;

BEGIN TRANSACTION;
    INSERT INTO traitement.Exploitation (id_station, date_exploitation, volume_produit_m3, dose_coagulant_mg_l, dose_chlore_mg_l,
                                         turbidite_traitee, chlore_residuel_mg_l, ecoli_traite, energie_kwh, cout_reactifs_dh)
    VALUES (1, '2030-01-01', 180000, 20, 2.5, 1.8, 0.4, 0, 70000, 15000);
    SET @ok = IIF((SELECT conforme FROM traitement.Lot_Production WHERE id_station = 1 AND date_production = '2030-01-01') = 0
              AND EXISTS (SELECT 1 FROM pilotage.Alerte WHERE date_alerte = '2030-01-01' AND categorie = 'TRAITEMENT' AND niveau = 'Critique'), 1, 0);
ROLLBACK;
EXEC test.sp_Affirmer N'Déclencheurs', N'Eau produite à 1,8 NTU -> lot non conforme et alerte critique', @ok;

BEGIN TRANSACTION;
    UPDATE n SET valeur_max = 45 FROM ref.Norme n JOIN ref.Parametre_Qualite p ON p.id_parametre = n.id_parametre
    WHERE p.code = 'NO3' AND n.usage = 'EAU_POTABLE';
    SET @ok = IIF(EXISTS (SELECT 1 FROM ref.Norme FOR SYSTEM_TIME ALL n JOIN ref.Parametre_Qualite p ON p.id_parametre = n.id_parametre
                          WHERE p.code = 'NO3' AND n.usage = 'EAU_POTABLE' AND n.valeur_max = 50)
              AND EXISTS (SELECT 1 FROM audit.Journal_Operation WHERE operation = 'NORME_MODIFICATION' AND objet = N'NO3 / EAU_POTABLE'), 1, 0);
ROLLBACK;
EXEC test.sp_Affirmer N'Déclencheurs', N'Modification d''une norme : ancienne valeur conservée (table temporelle) et journalisée', @ok;

SET @ok = IIF((SELECT COUNT(*) FROM ref.Norme FOR SYSTEM_TIME ALL n JOIN ref.Parametre_Qualite p ON p.id_parametre = n.id_parametre WHERE p.code = 'PFAS') = 2, 1, 0);
EXEC test.sp_Affirmer N'Déclencheurs', N'Historique de la norme PFAS : valeur provisoire puis limite européenne', @ok;
GO

/* =====================================================================================
   3. PROCÉDURES DE SURVEILLANCE (5.1)
   ===================================================================================== */
DECLARE @ok BIT, @det NVARCHAR(400), @n INT, @d NVARCHAR(100);

SET @det = NULL;
BEGIN TRY EXEC mesure.sp_EnregistrerPrelevement 'OER-AMONT', '2030-01-01', N'Test', NULL, N'[{"code":"XYZ","valeur":1}]'; END TRY
BEGIN CATCH SET @det = CONCAT(ERROR_NUMBER(), N' ', ERROR_MESSAGE()); END CATCH;
SET @ok = IIF(@det LIKE N'50023%', 1, 0);
EXEC test.sp_Affirmer N'Surveillance', N'Prélèvement avec un paramètre inconnu refusé (erreur 50023)', @ok, @det;

SET @det = NULL;
BEGIN TRY EXEC mesure.sp_IntegrerMesuresSonde N'{pas du json'; END TRY
BEGIN CATCH SET @det = CONCAT(ERROR_NUMBER(), N' ', ERROR_MESSAGE()); END CATCH;
SET @ok = IIF(@det LIKE N'50020%', 1, 0);
EXEC test.sp_Affirmer N'Surveillance', N'Lot de sondes au JSON invalide refusé (erreur 50020)', @ok, @det;

DECLARE @r TABLE (n INT);
BEGIN TRANSACTION;
    INSERT INTO @r EXEC mesure.sp_IntegrerMesuresSonde N'[{"point":"OER-AMONT","date":"2030-01-01","turbidite":5,"conductivite":500,"ph":7.9,"oxygene":9}]';
    INSERT INTO @r EXEC mesure.sp_IntegrerMesuresSonde N'[{"point":"OER-AMONT","date":"2030-01-01","turbidite":6,"conductivite":500,"ph":7.9,"oxygene":9}]';
    SET @ok = IIF((SELECT COUNT(*) FROM mesure.Mesure_Sonde WHERE date_mesure = '2030-01-01') = 1
              AND (SELECT turbidite_ntu FROM mesure.Mesure_Sonde WHERE date_mesure = '2030-01-01') = 6, 1, 0);
ROLLBACK;
EXEC test.sp_Affirmer N'Surveillance', N'Intégration des sondes idempotente (MERGE : la 2e livraison corrige la 1re)', @ok;

/* Pollution injectée : un panache salin et organique en aval de la zone industrielle doit produire un incident
   attribué à la tannerie, une prévision d'arrivée au captage et une alerte pour la station. */
DECLARE @fin DATE = (SELECT MAX(date_mesure) FROM mesure.Mesure_Sonde), @jour DATE;
SET @jour = DATEADD(DAY, 1, @fin);
BEGIN TRANSACTION;
    -- isolement : un épisode déjà ouvert dans les 3 jours précédents bloquerait le nouvel incident (déduplication)
    DELETE pp FROM pilotage.Prevision_Propagation pp JOIN pilotage.Incident i ON i.id_incident = pp.id_incident WHERE i.date_detection >= DATEADD(DAY, -3, @jour);
    DELETE iv FROM pilotage.Intervention iv JOIN pilotage.Incident i ON i.id_incident = iv.id_incident WHERE i.date_detection >= DATEADD(DAY, -3, @jour);
    DELETE FROM pilotage.Incident WHERE date_detection >= DATEADD(DAY, -3, @jour);
    INSERT INTO mesure.Mesure_Sonde (id_point, date_mesure, temperature_c, ph, conductivite_us, turbidite_ntu, oxygene_mg_l, nitrates_mg_l, ammonium_mg_l, cot_mg_l, chlorophylle_ug_l, phycocyanine_ug_l)
    SELECT s.id_point, @jour, s.temperature_c, s.ph + IIF(p.code = 'OER-AVAL-INDUS', 0.5, 0),
           s.conductivite_us + IIF(p.code = 'OER-AVAL-INDUS', 1400, 0), s.turbidite_ntu + IIF(p.code = 'OER-AVAL-INDUS', 9, 0),
           s.oxygene_mg_l - IIF(p.code = 'OER-AVAL-INDUS', 2, 0), s.nitrates_mg_l, s.ammonium_mg_l + IIF(p.code = 'OER-AVAL-INDUS', 1.8, 0),
           s.cot_mg_l + IIF(p.code = 'OER-AVAL-INDUS', 7, 0), s.chlorophylle_ug_l, s.phycocyanine_ug_l
    FROM mesure.v_Sonde_Nettoyee s JOIN terrain.Point_Surveillance p ON p.id_point = s.id_point
    WHERE s.date_mesure = @fin;
    EXEC @n = pilotage.sp_DetecterPollutions @jour;
    SET @ok = IIF(EXISTS (SELECT 1 FROM pilotage.v_Incidents WHERE date_detection = @jour AND point = 'OER-AVAL-INDUS' AND source_presumee = 'TANNERIE')
              AND EXISTS (SELECT 1 FROM pilotage.Prevision_Propagation pp JOIN pilotage.Incident i ON i.id_incident = pp.id_incident
                          JOIN terrain.Point_Surveillance c ON c.id_point = pp.id_point AND c.code = 'CAPTAGE-OER' WHERE i.date_detection = @jour)
              AND EXISTS (SELECT 1 FROM pilotage.Alerte WHERE date_alerte = @jour AND categorie = 'PROPAGATION')
              AND EXISTS (SELECT 1 FROM pilotage.Intervention WHERE date_ouverture = @jour AND type_intervention = 'INSPECTION_SOURCE'), 1, 0);
ROLLBACK;
EXEC test.sp_Affirmer N'Surveillance', N'Panache injecté -> incident, source = tannerie, propagation au captage, alerte et inspection', @ok;

EXEC pilotage.sp_SimulerDeversement 'TANNERIE', '2026-06-01', 1.0, 2, 0, @d OUTPUT;
SET @ok = IIF(@d LIKE N'FERMETURE%', 1, 0);
EXEC pilotage.sp_SimulerDeversement 'ELEVAGE', '2026-06-01', 1.0, 2, 0, @d OUTPUT;
SET @ok = IIF(@ok = 1 AND @d LIKE N'AJUSTEMENT%', 1, 0);
EXEC test.sp_Affirmer N'Surveillance', N'Simulation de déversement : chrome de tannerie -> fermeture du captage ; effluent d''élevage -> ajustement', @ok;

DECLARE @src TABLE (source VARCHAR(20), type_source VARCHAR(12), chemin NVARCHAR(400), distance_km FLOAT, transit_h DECIMAL(7,1), transit_j DECIMAL(5,1));
INSERT INTO @src EXEC terrain.sp_SourcesAmont 'CAPTAGE-OER';
SET @ok = IIF((SELECT COUNT(*) FROM @src) = 7 AND (SELECT TOP (1) source FROM @src ORDER BY distance_km DESC) = 'STEP-VILLE', 1, 0);
EXEC test.sp_Affirmer N'Surveillance', N'Graphe : 7 sources en amont du captage, la station d''épuration est la plus éloignée', @ok;

SET @ok = IIF(EXISTS (SELECT 1 FROM mesure.Mesure_Sonde s JOIN mesure.v_Sonde_Nettoyee v ON v.id_point = s.id_point AND v.date_mesure = s.date_mesure
                      WHERE s.turbidite_ntu IS NULL AND v.turbidite_ntu IS NOT NULL), 1, 0);
EXEC test.sp_Affirmer N'Surveillance', N'Nettoyage : les trous de transmission sont comblés par la dernière valeur connue', @ok;

SET @ok = IIF(EXISTS (SELECT 1 FROM mesure.Mesure_Sonde WHERE statut_donnee = 'SUSPECTE'), 1, 0);
EXEC test.sp_Affirmer N'Surveillance', N'Le capteur figé et les valeurs aberrantes de l''historique sont marqués SUSPECTE', @ok;

SET @ok = IIF(NOT EXISTS (SELECT v.id_point, v.id_parametre FROM mesure.v_Compteur_Conformite v WITH (NOEXPAND)
                          EXCEPT
                          SELECT p.id_point, r.id_parametre FROM mesure.Resultat_Analyse r JOIN mesure.Prelevement p ON p.id_prelevement = r.id_prelevement)
              AND (SELECT SUM(nb_analyses) FROM mesure.v_Compteur_Conformite WITH (NOEXPAND)) = (SELECT COUNT(*) FROM mesure.Resultat_Analyse), 1, 0);
EXEC test.sp_Affirmer N'Surveillance', N'Vue indexée de conformité cohérente avec les résultats', @ok;

SET @ok = IIF((SELECT rappel_pct FROM pilotage.v_Performance_Detection) >= 70, 1, 0);
SELECT @det = CONCAT(N'rappel ', rappel_pct, N' %, précision ', precision_pct, N' %') FROM pilotage.v_Performance_Detection;
EXEC test.sp_Affirmer N'Surveillance', N'Détection sur l''historique : au moins 70 % des événements simulés détectés', @ok, @det;
GO

/* =====================================================================================
   4. PROCÉDURES DE TRAITEMENT (5.2)
   ===================================================================================== */
DECLARE @ok BIT, @det NVARCHAR(400), @n INT;

SET @ok = IIF((SELECT COUNT(*) FROM traitement.Recommandation_Dosage WHERE origine = 'REGLE') = (SELECT COUNT(*) FROM traitement.Exploitation)
          AND (SELECT COUNT(*) FROM traitement.v_Comparaison_Dosage WHERE origine = 'REGLE') = (SELECT COUNT(*) FROM traitement.Exploitation), 1, 0);
EXEC test.sp_Affirmer N'Traitement', N'Une recommandation de la consigne par jour et par station, rejouée dans le jumeau numérique', @ok;

SET @ok = IIF(NOT EXISTS (SELECT 1 FROM traitement.Exploitation e WHERE NOT EXISTS
                          (SELECT 1 FROM traitement.Lot_Production l WHERE l.id_station = e.id_station AND l.date_production = e.date_exploitation)), 1, 0);
EXEC test.sp_Affirmer N'Traitement', N'Chaque journée d''exploitation a son lot de production', @ok;

SET @det = NULL;
BEGIN TRY EXEC traitement.sp_DeciderRecommandation 1, 'PEUT-ETRE'; END TRY
BEGIN CATCH SET @det = CONCAT(ERROR_NUMBER(), N' ', ERROR_MESSAGE()); END CATCH;
SET @ok = IIF(@det LIKE N'50041%', 1, 0);
EXEC test.sp_Affirmer N'Traitement', N'Décision d''opérateur invalide refusée (erreur 50041)', @ok, @det;

BEGIN TRANSACTION;
    DECLARE @reco INT = (SELECT TOP (1) id_recommandation FROM traitement.Recommandation_Dosage WHERE statut = 'PROPOSEE');
    EXEC traitement.sp_DeciderRecommandation @reco, 'APPLIQUEE', N'test';
    SET @ok = IIF((SELECT statut FROM traitement.Recommandation_Dosage WHERE id_recommandation = @reco) = 'APPLIQUEE'
              AND EXISTS (SELECT 1 FROM audit.Journal_Operation WHERE operation = 'DECISION_DOSAGE' AND objet = CONCAT(N'Recommandation ', @reco)), 1, 0);
ROLLBACK;
EXEC test.sp_Affirmer N'Traitement', N'Décision de l''opérateur enregistrée et journalisée', @ok;

-- maintenance : la règle de vibration signale la pompe d'exhaure avant au moins une de ses pannes
SET @ok = IIF(EXISTS (SELECT 1 FROM traitement.Panne p JOIN traitement.Equipement e ON e.id_equipement = p.id_equipement
                      JOIN pilotage.Alerte a ON a.id_equipement = p.id_equipement AND a.categorie = 'MAINTENANCE'
                      WHERE e.type_equipement = 'POMPE' AND a.date_alerte BETWEEN DATEADD(DAY, -15, p.date_panne) AND DATEADD(DAY, -1, p.date_panne)), 1, 0);
EXEC test.sp_Affirmer N'Traitement', N'Maintenance : une pompe dégradée est signalée avant sa panne', @ok;

SET @ok = IIF(EXISTS (SELECT 1 FROM traitement.v_Etat_Equipements WHERE code = 'FILTRE-3' AND perte_charge IS NOT NULL), 1, 0);
EXEC test.sp_Affirmer N'Traitement', N'État des équipements disponible (colmatage des filtres)', @ok;

SET @ok = IIF((SELECT COUNT(*) FROM reseau.v_Qualite_Secteur) > 2000
          AND (SELECT AVG(ABS(chlore_residuel_mg_l - chlore_attendu)) FROM reseau.v_Qualite_Secteur) < 0.3, 1, 0);
EXEC test.sp_Affirmer N'Traitement', N'Réseau : chlore mesuré cohérent avec la décroissance attendue après séjour', @ok;
GO

/* =====================================================================================
   5. IA ET ORCHESTRATION
   ===================================================================================== */
DECLARE @ok BIT, @det NVARCHAR(400), @id INT, @id2 INT;
DECLARE @r TABLE (n INT);

SET @det = NULL;
BEGIN TRY EXEC ia.sp_EnregistrerEntrainement 'INCONNU', 1, 1, 1, 1, N'{}', N'{}', NULL, 1, @id OUTPUT; END TRY
BEGIN CATCH SET @det = CONCAT(ERROR_NUMBER(), N' ', ERROR_MESSAGE()); END CATCH;
SET @ok = IIF(@det LIKE N'50050%', 1, 0);
EXEC test.sp_Affirmer N'IA', N'Entraînement d''un modèle inconnu refusé (erreur 50050)', @ok, @det;

BEGIN TRANSACTION;
    EXEC ia.sp_EnregistrerEntrainement 'GRU_BLOOM', 1, 10, 100, 20, N'{}', N'{"metrique_principale":"MAE"}', NULL, 1, @id OUTPUT;
    EXEC ia.sp_EnregistrerEntrainement 'GRU_BLOOM', 1, 10, 100, 20, N'{}', N'{"metrique_principale":"MAE"}', NULL, 1, @id2 OUTPUT;
    SET @ok = IIF((SELECT en_production FROM ia.Entrainement WHERE id_entrainement = @id) = 0
              AND (SELECT en_production FROM ia.Entrainement WHERE id_entrainement = @id2) = 1, 1, 0);
ROLLBACK;
EXEC test.sp_Affirmer N'IA', N'Un seul entraînement en production par modèle', @ok;

BEGIN TRANSACTION;
    EXEC ia.sp_EnregistrerEntrainement 'MLP_ECOLI', 1, 10, 100, 20, N'{}', N'{"metrique_principale":"F2"}', NULL, 1, @id OUTPUT;
    DELETE FROM @r;
    DECLARE @json NVARCHAR(MAX) = CONCAT(N'[{"id_entrainement":', @id, N',"type_prevision":"RISQUE_ECOLI","point":"OER-AVAL-VILLE","date_generation":"2030-01-01","date_cible":"2030-01-01","horizon_j":0,"valeur":0.9}]');
    INSERT INTO @r EXEC ia.sp_EnregistrerPrevisions @json;
    EXEC pilotage.sp_AlerterRisqueMicrobio '2030-01-01';
    SET @ok = IIF((SELECT n FROM @r) = 1
              AND EXISTS (SELECT 1 FROM pilotage.Alerte WHERE date_alerte = '2030-01-01' AND categorie = 'MICROBIOLOGIE' AND origine = 'IA' AND niveau = 'Critique')
              AND EXISTS (SELECT 1 FROM pilotage.Intervention WHERE date_ouverture = '2030-01-01' AND type_intervention = 'PRELEVEMENT_RENFORCE'), 1, 0);
ROLLBACK;
EXEC test.sp_Affirmer N'IA', N'Risque E. coli prévu à 90 % -> alerte critique et prélèvement renforcé avant le résultat du laboratoire', @ok;

-- dérive : un modèle dont l'erreur récente explose déclenche une alerte
DECLARE @fin DATE = (SELECT MAX(date_mesure) FROM mesure.Mesure_Sonde);
BEGIN TRANSACTION;
    DELETE n FROM pilotage.Notification n JOIN pilotage.Alerte a ON a.id_alerte = n.id_alerte WHERE a.categorie = 'DERIVE_MODELE';
    DELETE FROM pilotage.Alerte WHERE categorie = 'DERIVE_MODELE';   -- isolement : une vraie alerte récente suspendrait la nouvelle
    EXEC ia.sp_EnregistrerEntrainement 'GRU_QUALITE', 1, 10, 100, 20, N'{}',
         N'{"metrique_principale":"MAE","mae_reference":{"TURBIDITE_CAPTAGE":0.5}}', NULL, 1, @id OUTPUT;
    INSERT INTO ia.Prevision (id_entrainement, type_prevision, id_point, date_generation, date_cible, horizon_j, valeur)
    SELECT @id, 'TURBIDITE_CAPTAGE', s.id_point, DATEADD(DAY, -1, s.date_mesure), s.date_mesure, 1, s.turbidite_ntu + 5
    FROM mesure.Mesure_Sonde s JOIN terrain.Point_Surveillance p ON p.id_point = s.id_point AND p.code = 'CAPTAGE-OER'
    WHERE s.date_mesure > DATEADD(DAY, -20, @fin) AND s.turbidite_ntu IS NOT NULL;
    DECLARE @nd INT;
    EXEC @nd = ia.sp_SurveillerDerive @fin;
    SET @ok = IIF(@nd >= 1 AND EXISTS (SELECT 1 FROM pilotage.Alerte WHERE categorie = 'DERIVE_MODELE' AND date_alerte = @fin AND message LIKE N'%GRU_QUALITE%'), 1, 0);
ROLLBACK;
EXEC test.sp_Affirmer N'IA', N'Dérive : erreur récente 10 fois l''erreur de référence -> alerte de réentraînement', @ok;

-- mode de détection : quand l'IA a noté la journée (sans anomalie), la règle n'intervient pas (mode 2) ; en mode 3 elle s'ajoute
DECLARE @dj DATE, @pj INT, @n2 INT, @n3 INT;
SELECT TOP (1) @dj = i.date_detection, @pj = i.id_point_detection
FROM pilotage.Incident i
WHERE i.origine_detection = 'REGLE'
  AND NOT EXISTS (SELECT 1 FROM pilotage.Incident k WHERE k.id_point_detection = i.id_point_detection
                    AND k.date_detection BETWEEN DATEADD(DAY, -3, i.date_detection) AND DATEADD(DAY, -1, i.date_detection))
ORDER BY i.date_detection;
BEGIN TRANSACTION;
    DELETE pp FROM pilotage.Prevision_Propagation pp JOIN pilotage.Incident i ON i.id_incident = pp.id_incident WHERE i.date_detection = @dj;
    DELETE iv FROM pilotage.Intervention iv JOIN pilotage.Incident i ON i.id_incident = iv.id_incident WHERE i.date_detection = @dj;
    DELETE FROM pilotage.Incident WHERE date_detection = @dj;
    EXEC ia.sp_EnregistrerEntrainement 'NBM_POLLUTION', 1, 10, 100, 20, N'{}', N'{"metrique_principale":"F1"}', NULL, 1, @id OUTPUT;
    INSERT INTO ia.Score_Anomalie (id_entrainement, type_objet, id_objet, date_score, score, seuil, est_anomalie)
    VALUES (@id, 'POINT', @pj, @dj, 0.5, 1.0, 0);
    EXEC @n2 = pilotage.sp_DetecterPollutions @dj;
    UPDATE ref.Parametre SET valeur = 3 WHERE code = 'MODE_DETECTION_POLLUTION';
    EXEC @n3 = pilotage.sp_DetecterPollutions @dj;
    SET @ok = IIF(@dj IS NOT NULL AND @n2 = 0 AND @n3 >= 1, 1, 0);
    SET @det = CONCAT(N'jour ', @dj, N' : mode 2 -> ', @n2, N' incident(s), mode 3 -> ', @n3);
ROLLBACK;
EXEC test.sp_Affirmer N'IA', N'Mode de détection 2 : la règle ne sert que de secours quand l''IA n''a pas noté la journée', @ok, @det;

-- épisode de bassin : la référence amont est anormale -> seuls les points aval nettement plus anormaux ouvrent un incident
DECLARE @db DATE = (SELECT TOP (1) m.date_jour FROM mesure.Meteo m
                    WHERE (SELECT SUM(pluie_mm) FROM mesure.Meteo x WHERE x.date_jour BETWEEN DATEADD(DAY, -2, m.date_jour) AND m.date_jour) > 10
                      AND NOT EXISTS (SELECT 1 FROM pilotage.Incident i WHERE i.date_detection BETWEEN DATEADD(DAY, -3, m.date_jour) AND m.date_jour)
                    ORDER BY m.date_jour DESC);
DECLARE @nb INT;
BEGIN TRANSACTION;
    EXEC ia.sp_EnregistrerEntrainement 'NBM_POLLUTION', 1, 10, 100, 20, N'{}', N'{"metrique_principale":"F1"}', NULL, 1, @id OUTPUT;
    INSERT INTO ia.Score_Anomalie (id_entrainement, type_objet, id_objet, date_score, score, seuil, est_anomalie)
    SELECT @id, 'POINT', p.id_point, @db, v.r, 1.0, 1
    FROM (VALUES ('OER-AMONT', 1.4), ('OER-AVAL-VILLE', 1.5), ('OER-AVAL-INDUS', 3.0)) v(code, r)
    JOIN terrain.Point_Surveillance p ON p.code = v.code;
    EXEC @nb = pilotage.sp_DetecterPollutions @db;
    SET @ok = IIF(@db IS NOT NULL AND @nb = 1
                  AND EXISTS (SELECT 1 FROM pilotage.Incident i JOIN terrain.Point_Surveillance p ON p.id_point = i.id_point_detection
                              WHERE i.date_detection = @db AND p.code = 'OER-AVAL-INDUS')
                  AND EXISTS (SELECT 1 FROM pilotage.Alerte WHERE date_alerte = @db AND categorie = 'EPISODE_BASSIN'), 1, 0);
    SET @det = CONCAT(N'jour ', @db, N' : ', @nb, N' incident(s) sur 3 candidats');
ROLLBACK;
EXEC test.sp_Affirmer N'IA', N'Épisode de bassin : référence amont anormale, seul le point nettement plus anormal est retenu', @ok, @det;

SET @ok = IIF(NOT EXISTS (SELECT 1 FROM pilotage.Notification WHERE statut = 'A_ENVOYER')
          AND EXISTS (SELECT 1 FROM pilotage.Notification WHERE statut = 'ENVOYEE'), 1, 0);
EXEC test.sp_Affirmer N'IA', N'File de notifications entièrement consommée (UPDLOCK, READPAST)', @ok;

EXEC pilotage.sp_TraitementQuotidien @date = @fin, @afficher = 0;
SET @ok = IIF((SELECT TOP (1) statut FROM audit.Execution_Traitement ORDER BY id_execution DESC) = 'SUCCES'
          AND (SELECT COUNT(*) FROM audit.Etape_Traitement WHERE id_execution = (SELECT MAX(id_execution) FROM audit.Execution_Traitement)) = 11, 1, 0);
EXEC test.sp_Affirmer N'IA', N'Traitement quotidien : 11 étapes en succès', @ok;
GO

/* =====================================================================================
   6. SÉCURITÉ
   ===================================================================================== */
DECLARE @ok BIT, @n1 INT, @n2 INT, @n3 INT, @contact NVARCHAR(120), @det NVARCHAR(400);
EXECUTE AS USER = 'u_exploitant_nap'; SELECT @n1 = COUNT(*) FROM traitement.Exploitation; REVERT;
EXECUTE AS USER = 'u_exploitant_oer'; SELECT @n2 = COUNT(*) FROM traitement.Exploitation WHERE id_station = 2; REVERT;
EXECUTE AS USER = 'u_direction';      SELECT @n3 = COUNT(*) FROM traitement.Exploitation; REVERT;
SET @ok = IIF(@n1 = (SELECT COUNT(*) FROM traitement.Exploitation WHERE id_station = 2) AND @n2 = 0
              AND @n3 = (SELECT COUNT(*) FROM traitement.Exploitation), 1, 0);
SET @det = CONCAT(N'nap=', @n1, N' oer->nap=', @n2, N' direction=', @n3);
EXEC test.sp_Affirmer N'Sécurité', N'Sécurité au niveau des lignes : chaque exploitant ne voit que sa station', @ok, @det;

EXECUTE AS USER = 'u_veille'; SELECT TOP (1) @contact = contact_exploitant FROM terrain.Source_Pollution ORDER BY id_source; REVERT;
SET @ok = IIF(@contact LIKE N'%XXX%' AND @contact <> (SELECT TOP (1) contact_exploitant FROM terrain.Source_Pollution ORDER BY id_source), 1, 0);
EXEC test.sp_Affirmer N'Sécurité', N'Masquage dynamique : la cellule de veille voit les contacts masqués', @ok, @contact;

SET @det = NULL;
BEGIN TRY
    EXECUTE AS USER = 'u_sante';
    SELECT @n1 = COUNT(*) FROM terrain.Source_Pollution;
    REVERT;
END TRY
BEGIN CATCH SET @det = ERROR_MESSAGE(); REVERT; END CATCH;
SET @ok = IIF(@det IS NOT NULL, 1, 0);
EXEC test.sp_Affirmer N'Sécurité', N'L''autorité sanitaire n''accède pas aux données des industriels', @ok, @det;

SET @det = NULL;
BEGIN TRY
    EXECUTE AS USER = 'u_labo';
    SELECT @n1 = COUNT(*) FROM audit.Journal_Operation;
    REVERT;
END TRY
BEGIN CATCH SET @det = ERROR_MESSAGE(); REVERT; END CATCH;
SET @ok = IIF(@det IS NOT NULL, 1, 0);
EXEC test.sp_Affirmer N'Sécurité', N'Le journal d''audit est interdit aux rôles opérationnels', @ok, @det;
GO

/* =====================================================================================
   7. COHÉRENCE DES DONNÉES
   ===================================================================================== */
DECLARE @ok BIT;
SET @ok = IIF((SELECT COUNT(*) FROM mesure.Mesure_Sonde) = 6 * (SELECT COUNT(*) FROM ref.Calendrier)
          AND (SELECT COUNT(*) FROM mesure.Evenement_Simule) >= 30
          AND (SELECT COUNT(*) FROM mesure.Resultat_Analyse) > 15000
          AND (SELECT COUNT(*) FROM traitement.Panne) >= 10, 1, 0);
EXEC test.sp_Affirmer N'Données', N'Volumétrie attendue : 6 sondes x 730 jours, ≥ 30 événements, > 15 000 analyses, ≥ 10 pannes', @ok;

SET @ok = IIF(NOT EXISTS (SELECT 1 FROM mesure.Resultat_Analyse r JOIN ref.Parametre_Qualite p ON p.id_parametre = r.id_parametre
                          WHERE r.sous_lq = 1 AND p.famille <> 'MICROBIOLOGIQUE' AND ABS(r.valeur - p.limite_quantification / 2) > 1e-6), 1, 0);
EXEC test.sp_Affirmer N'Données', N'Valeurs sous la limite de quantification enregistrées à LQ/2', @ok;

SET @ok = IIF(NOT EXISTS (SELECT 1 FROM pilotage.Incident WHERE statut = 'CONFIRME' AND id_evenement_reel IS NULL)
          AND NOT EXISTS (SELECT 1 FROM pilotage.Intervention WHERE statut = 'CLOTUREE' AND date_cloture IS NULL), 1, 0);
EXEC test.sp_Affirmer N'Données', N'Incidents confirmés rattachés à un événement ; interventions closes datées', @ok;
GO

/* ---------------------------------------------------------------- Bilan */
SELECT groupe, test, statut, detail FROM test.Resultat ORDER BY id_test;
SELECT COUNT(*) AS tests, SUM(IIF(statut = 'SUCCES', 1, 0)) AS succes, SUM(IIF(statut = 'ECHEC', 1, 0)) AS echecs FROM test.Resultat;
IF EXISTS (SELECT 1 FROM test.Resultat WHERE statut = 'ECHEC')
    RAISERROR(N'11 — Des tests unitaires sont en ECHEC.', 16, 1);
ELSE
    PRINT N'11 — Tous les tests unitaires sont en SUCCES.';
GO

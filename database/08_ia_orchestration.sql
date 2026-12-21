/* =====================================================================================
   SIGIE-Q — Fichier 08 : échanges avec les modèles d'IA et orchestration quotidienne
     A. Exports (Python lit les données par ces procédures)
     B. Imports (Python écrit entraînements, prévisions, scores, traçages, recommandations en JSON)
     C. Surveillance de la dérive des modèles
     D. File de notifications (UPDLOCK + READPAST : plusieurs expéditeurs sans doublon)
     E. Traitement quotidien orchestré (étapes isolées, journalisées) et rejeu de l'historique
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE QualiteEau;
GO

/* =====================================================================================
   A. EXPORTS
   ===================================================================================== */
-- Sondes nettoyées + météo + calendrier (une ligne par point et par jour).
CREATE OR ALTER PROCEDURE ia.sp_Export_Sondes
AS
BEGIN
    SET NOCOUNT ON;
    SELECT v.date_mesure, v.point, v.type_point, CAST(v.pk_km AS FLOAT) AS pk_km,
           CAST(v.temperature_c AS FLOAT) AS temperature_c, CAST(v.ph AS FLOAT) AS ph, CAST(v.conductivite_us AS FLOAT) AS conductivite_us,
           CAST(v.turbidite_ntu AS FLOAT) AS turbidite_ntu, CAST(v.oxygene_mg_l AS FLOAT) AS oxygene_mg_l,
           CAST(v.nitrates_mg_l AS FLOAT) AS nitrates_mg_l, CAST(v.ammonium_mg_l AS FLOAT) AS ammonium_mg_l,
           CAST(v.cot_mg_l AS FLOAT) AS cot_mg_l, CAST(v.chlorophylle_ug_l AS FLOAT) AS chlorophylle_ug_l,
           CAST(v.phycocyanine_ug_l AS FLOAT) AS phycocyanine_ug_l, v.impute, IIF(v.statut_donnee = 'SUSPECTE', 1, 0) AS suspecte,
           CAST(m.pluie_mm AS FLOAT) AS pluie_mm, CAST(m.temperature_air_c AS FLOAT) AS temperature_air_c,
           CAST(m.ensoleillement_h AS FLOAT) AS ensoleillement_h,
           CAST(c.campagne_sucriere AS INT) AS campagne_sucriere, CAST(c.periode_fertilisation AS INT) AS periode_fertilisation,
           c.jour_annee
    FROM mesure.v_Sonde_Nettoyee v
    JOIN mesure.Meteo m ON m.date_jour = v.date_mesure
    JOIN ref.Calendrier c ON c.date_jour = v.date_mesure
    ORDER BY v.point, v.date_mesure;
END;
GO

-- Résultats de laboratoire validés des eaux de surface (format long).
CREATE OR ALTER PROCEDURE ia.sp_Export_Labo
AS
BEGIN
    SET NOCOUNT ON;
    SELECT r.date_prelevement, r.point, r.type_point, r.parametre, r.valeur, CAST(r.sous_lq AS INT) AS sous_lq
    FROM mesure.v_Resultats r
    WHERE r.type_point IN ('RIVIERE','RETENUE','CAPTAGE') AND r.statut = 'VALIDE'
    ORDER BY r.date_prelevement, r.point, r.parametre;
END;
GO

CREATE OR ALTER PROCEDURE ia.sp_Export_Exploitation
AS
BEGIN
    SET NOCOUNT ON;
    SELECT st.code AS station, st.type_ressource, e.date_exploitation, e.volume_produit_m3,
           CAST(e.turbidite_brute AS FLOAT) AS turbidite_brute, CAST(e.ph_brut AS FLOAT) AS ph_brut, CAST(e.temperature_c AS FLOAT) AS temperature_c,
           CAST(e.cot_brut AS FLOAT) AS cot_brut, CAST(e.ammonium_brut AS FLOAT) AS ammonium_brut, CAST(e.nitrates_brut AS FLOAT) AS nitrates_brut,
           CAST(e.phycocyanine_brute AS FLOAT) AS phycocyanine_brute, CAST(e.pesticides_brut_ug_l AS FLOAT) AS pesticides_brut_ug_l,
           CAST(e.dose_coagulant_mg_l AS FLOAT) AS dose_coagulant_mg_l, CAST(e.dose_cap_mg_l AS FLOAT) AS dose_cap_mg_l,
           CAST(e.dose_chlore_mg_l AS FLOAT) AS dose_chlore_mg_l, CAST(e.taux_denitratation_pct AS FLOAT) AS taux_denitratation_pct,
           CAST(e.turbidite_traitee AS FLOAT) AS turbidite_traitee, CAST(e.cot_traite AS FLOAT) AS cot_traite,
           CAST(e.chlore_residuel_mg_l AS FLOAT) AS chlore_residuel_mg_l, CAST(e.aluminium_ug_l AS FLOAT) AS aluminium_ug_l,
           CAST(e.thm_ug_l AS FLOAT) AS thm_ug_l, CAST(e.nitrates_traite AS FLOAT) AS nitrates_traite,
           CAST(e.pesticides_traite_ug_l AS FLOAT) AS pesticides_traite_ug_l, e.ecoli_traite, e.energie_kwh,
           CAST(e.cout_reactifs_dh AS FLOAT) AS cout_reactifs_dh
    FROM traitement.Exploitation e
    JOIN traitement.Station st ON st.id_station = e.id_station
    ORDER BY st.code, e.date_exploitation;
END;
GO

-- Capteurs des équipements, avec le nombre de jours avant la prochaine panne (étiquette d'évaluation).
CREATE OR ALTER PROCEDURE ia.sp_Export_Equipements
AS
BEGIN
    SET NOCOUNT ON;
    SELECT eq.code AS equipement, eq.type_equipement, st.code AS station, m.date_mesure,
           CAST(m.vibration_mm_s AS FLOAT) AS vibration_mm_s, CAST(m.temperature_palier_c AS FLOAT) AS temperature_palier_c,
           CAST(m.courant_a AS FLOAT) AS courant_a, CAST(m.debit_m3h AS FLOAT) AS debit_m3h,
           CAST(m.perte_charge_m AS FLOAT) AS perte_charge_m, CAST(m.heures_marche AS FLOAT) AS heures_marche,
           CAST(eq.seuil_vibration_mm_s AS FLOAT) AS seuil_vibration,
           DATEDIFF(DAY, m.date_mesure, pa.date_panne) AS jours_avant_panne,
           DATEDIFF(DAY, pp.date_panne, m.date_mesure) AS jours_depuis_panne
    FROM traitement.Mesure_Equipement m
    JOIN traitement.Equipement eq ON eq.id_equipement = m.id_equipement
    JOIN traitement.Station st ON st.id_station = eq.id_station
    OUTER APPLY (SELECT TOP (1) p.date_panne FROM traitement.Panne p
                 WHERE p.id_equipement = m.id_equipement AND p.date_panne >= m.date_mesure ORDER BY p.date_panne) pa
    OUTER APPLY (SELECT TOP (1) p.date_panne FROM traitement.Panne p
                 WHERE p.id_equipement = m.id_equipement AND p.date_panne <= m.date_mesure ORDER BY p.date_panne DESC) pp
    WHERE eq.type_equipement IN ('POMPE','POMPE_DOSEUSE')
    ORDER BY eq.code, m.date_mesure;
END;
GO

-- Vérité terrain : pour chaque événement simulé et chaque point aval équipé d'une sonde, la fenêtre de passage.
CREATE OR ALTER PROCEDURE ia.sp_Export_Evenements
AS
BEGIN
    SET NOCOUNT ON;
    SELECT e.id_evenement, s.code AS source, s.type_source, e.type_evenement, e.date_debut, e.duree_j, e.intensite,
           f.code AS point, f.date_arrivee AS debut_passage,
           DATEADD(DAY, e.duree_j - 1 + IIF(f.type_point IN ('RETENUE','CAPTAGE'), 3, 0), f.date_arrivee) AS fin_passage,
           CAST(f.attenuation AS FLOAT) AS attenuation
    FROM mesure.Evenement_Simule e
    JOIN terrain.Source_Pollution s ON s.id_source = e.id_source
    CROSS APPLY terrain.fn_PropagationDepuis(s.pk_km, e.date_debut) f
    JOIN terrain.Point_Surveillance p ON p.id_point = f.id_point AND p.sonde_continue = 1
    ORDER BY e.date_debut, f.distance_km;
END;
GO

-- Empreintes des sources, positions et constantes de propagation (augmentation de données du traçage).
CREATE OR ALTER PROCEDURE ia.sp_Export_Signatures
AS
BEGIN
    SET NOCOUNT ON;
    SELECT s.code AS source, s.type_source, CAST(s.pk_km AS FLOAT) AS pk_source, pq.code AS parametre, pq.famille,
           CAST(pq.mesure_sonde AS INT) AS mesure_sonde, sg.apport
    FROM terrain.Signature_Source sg
    JOIN terrain.Source_Pollution s ON s.id_source = sg.id_source
    JOIN ref.Parametre_Qualite pq ON pq.id_parametre = sg.id_parametre
    ORDER BY s.pk_km, pq.code;
END;
GO

CREATE OR ALTER PROCEDURE ia.sp_Export_Reference
AS
BEGIN
    SET NOCOUNT ON;
    SELECT 'PARAMETRE' AS type_ligne, code, NULL AS type_point, valeur AS valeur, NULL AS pk_km FROM ref.Parametre
    UNION ALL
    SELECT 'POINT', code, type_point, NULL, CAST(pk_km AS FLOAT) FROM terrain.Point_Surveillance WHERE actif = 1;
END;
GO

/* =====================================================================================
   B. IMPORTS
   ===================================================================================== */
CREATE OR ALTER PROCEDURE ia.sp_EnregistrerEntrainement
    @code_modele VARCHAR(20), @duree_s FLOAT, @nb_epoques INT, @nb_app INT, @nb_test INT,
    @hyperparametres NVARCHAR(MAX), @metriques NVARCHAR(MAX), @fichier_modele NVARCHAR(260),
    @en_production BIT = 1, @id_entrainement INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @id_modele INT = (SELECT id_modele FROM ia.Modele WHERE code = @code_modele);
    IF @id_modele IS NULL THROW 50050, N'Modèle inconnu dans ia.Modele.', 1;
    BEGIN TRANSACTION;
    IF @en_production = 1                     -- un seul entraînement en production par modèle
        UPDATE ia.Entrainement SET en_production = 0 WHERE id_modele = @id_modele AND en_production = 1;
    INSERT INTO ia.Entrainement (id_modele, duree_s, nb_epoques, nb_app, nb_test, hyperparametres, metriques, fichier_modele, en_production)
    VALUES (@id_modele, @duree_s, @nb_epoques, @nb_app, @nb_test, @hyperparametres, @metriques, @fichier_modele, @en_production);
    SET @id_entrainement = SCOPE_IDENTITY();
    COMMIT;
END;
GO

-- [{"id_entrainement":1,"type_prevision":"TURBIDITE_CAPTAGE","point":"CAPTAGE-OER","date_generation":"...","date_cible":"...","horizon_j":1,"valeur":8.2,"borne_basse":6.1,"borne_haute":10.4}]
CREATE OR ALTER PROCEDURE ia.sp_EnregistrerPrevisions
    @json NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO ia.Prevision (id_entrainement, type_prevision, id_point, date_generation, date_cible, horizon_j, valeur, borne_basse, borne_haute)
    SELECT j.id_entrainement, j.type_prevision, p.id_point, j.date_generation, j.date_cible, j.horizon_j, j.valeur, j.borne_basse, j.borne_haute
    FROM OPENJSON(@json) WITH (id_entrainement INT, type_prevision VARCHAR(22), point VARCHAR(20), date_generation DATE, date_cible DATE,
                               horizon_j INT, valeur FLOAT, borne_basse FLOAT, borne_haute FLOAT) j
    JOIN terrain.Point_Surveillance p ON p.code = j.point COLLATE DATABASE_DEFAULT;
    SELECT @@ROWCOUNT;
END;
GO

-- [{"id_entrainement":1,"type_objet":"POINT","objet":"OER-AVAL-INDUS","date_score":"...","score":3.1,"seuil":1.0,"est_anomalie":true,"detail":{...}}]
CREATE OR ALTER PROCEDURE ia.sp_EnregistrerScoresAnomalie
    @json NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO ia.Score_Anomalie (id_entrainement, type_objet, id_objet, date_score, score, seuil, est_anomalie, detail)
    SELECT j.id_entrainement, j.type_objet, COALESCE(p.id_point, eq.id_equipement), j.date_score, j.score, j.seuil, j.est_anomalie, j.detail
    FROM OPENJSON(@json) WITH (id_entrainement INT, type_objet VARCHAR(10), objet VARCHAR(20), date_score DATE, score FLOAT, seuil FLOAT,
                               est_anomalie BIT, detail NVARCHAR(MAX) AS JSON) j
    LEFT JOIN terrain.Point_Surveillance p ON j.type_objet = 'POINT' AND p.code = j.objet COLLATE DATABASE_DEFAULT
    LEFT JOIN traitement.Equipement eq ON j.type_objet = 'EQUIPEMENT' AND eq.code = j.objet COLLATE DATABASE_DEFAULT
    WHERE COALESCE(p.id_point, eq.id_equipement) IS NOT NULL;
    SELECT @@ROWCOUNT;
END;
GO

-- [{"id_entrainement":1,"point":"OER-AVAL-INDUS","date_detection":"...","source":"TANNERIE","probabilite":0.81,"rang":1}]
CREATE OR ALTER PROCEDURE ia.sp_EnregistrerTracage
    @json NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO ia.Tracage (id_entrainement, id_point, date_detection, id_source, probabilite, rang)
    SELECT j.id_entrainement, p.id_point, j.date_detection, s.id_source, j.probabilite, j.rang
    FROM OPENJSON(@json) WITH (id_entrainement INT, point VARCHAR(20), date_detection DATE, source VARCHAR(20), probabilite FLOAT, rang INT) j
    JOIN terrain.Point_Surveillance p ON p.code = j.point COLLATE DATABASE_DEFAULT
    JOIN terrain.Source_Pollution s ON s.code = j.source COLLATE DATABASE_DEFAULT;
    SELECT @@ROWCOUNT;
END;
GO

-- Recommandations de dosage du modèle de procédé + optimiseur (origine IA).
CREATE OR ALTER PROCEDURE ia.sp_EnregistrerRecommandations
    @json NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    MERGE traitement.Recommandation_Dosage AS t
    USING (SELECT st.id_station, j.*, CAST(op.cout_dh_m3 * e.volume_produit_m3 AS DECIMAL(10,2)) AS cout_operateur
           FROM OPENJSON(@json) WITH (id_entrainement INT, station VARCHAR(12), date_cible DATE,
                dose_coagulant_mg_l FLOAT, dose_cap_mg_l FLOAT, dose_chlore_mg_l FLOAT, taux_denitratation_pct FLOAT,
                turbidite_prevue FLOAT, thm_prevu FLOAT, chlore_residuel_prevu FLOAT, nitrates_prevu FLOAT, cout_prevu_dh FLOAT) j
           JOIN traitement.Station st ON st.code = j.station COLLATE DATABASE_DEFAULT
           LEFT JOIN traitement.Exploitation e ON e.id_station = st.id_station AND e.date_exploitation = j.date_cible
           OUTER APPLY traitement.fn_ModeleProcede(e.turbidite_brute, e.cot_brut, e.ammonium_brut, e.temperature_c, e.pesticides_brut_ug_l,
                       e.nitrates_brut, e.dose_coagulant_mg_l, e.dose_cap_mg_l, e.dose_chlore_mg_l, e.taux_denitratation_pct) op) AS s
    ON t.id_station = s.id_station AND t.date_cible = s.date_cible AND t.origine = 'IA'
    WHEN MATCHED THEN UPDATE SET dose_coagulant_mg_l = s.dose_coagulant_mg_l, dose_cap_mg_l = s.dose_cap_mg_l, dose_chlore_mg_l = s.dose_chlore_mg_l,
         taux_denitratation_pct = s.taux_denitratation_pct, turbidite_prevue = s.turbidite_prevue, thm_prevu = s.thm_prevu,
         chlore_residuel_prevu = s.chlore_residuel_prevu, nitrates_prevu = s.nitrates_prevu, cout_prevu_dh = s.cout_prevu_dh,
         cout_operateur_dh = s.cout_operateur, id_entrainement = s.id_entrainement, statut = 'PROPOSEE'
    WHEN NOT MATCHED THEN INSERT (id_station, date_cible, origine, dose_coagulant_mg_l, dose_cap_mg_l, dose_chlore_mg_l, taux_denitratation_pct,
         turbidite_prevue, thm_prevu, chlore_residuel_prevu, nitrates_prevu, cout_prevu_dh, cout_operateur_dh, id_entrainement)
         VALUES (s.id_station, s.date_cible, 'IA', s.dose_coagulant_mg_l, s.dose_cap_mg_l, s.dose_chlore_mg_l, s.taux_denitratation_pct,
                 s.turbidite_prevue, s.thm_prevu, s.chlore_residuel_prevu, s.nitrates_prevu, s.cout_prevu_dh, s.cout_operateur, s.id_entrainement);
    SELECT @@ROWCOUNT;
END;
GO

/* =====================================================================================
   C. DÉRIVE DES MODÈLES
   ===================================================================================== */
/* Erreur des 30 derniers jours comparée à l'erreur de référence mesurée au test (métriques JSON :
   "mae_reference": {"TURBIDITE_CAPTAGE": ..}). Au-delà de la tolérance : alerte et réentraînement conseillé.
   Hystérésis : une seule alerte par modèle et par quinzaine. */
CREATE OR ALTER PROCEDURE ia.sp_SurveillerDerive
    @date DATE, @afficher BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @tol FLOAT = ref.fn_Parametre('TOLERANCE_DERIVE');
    DECLARE @etat TABLE (modele VARCHAR(20), type_prevision VARCHAR(22), n INT, mae_recente FLOAT, mae_reference FLOAT, ratio FLOAT);

    INSERT INTO @etat
    SELECT e.modele, e.type_prevision, COUNT(*), AVG(ABS(e.prevu - e.observe)), r.mae_ref, AVG(ABS(e.prevu - e.observe)) / NULLIF(r.mae_ref, 0)
    FROM ia.v_Erreur_Previsions e
    JOIN ia.Entrainement en ON en.id_entrainement = e.id_entrainement AND en.en_production = 1
    CROSS APPLY (SELECT TRY_CAST(JSON_VALUE(en.metriques, CONCAT('$.mae_reference.', e.type_prevision)) AS FLOAT) AS mae_ref) r
    WHERE e.observe IS NOT NULL AND e.date_cible BETWEEN DATEADD(DAY, -29, @date) AND @date
      AND e.horizon_j = IIF(e.type_prevision = 'CHLOROPHYLLE_RETENUE', 7, 1)
    GROUP BY e.modele, e.type_prevision, r.mae_ref
    HAVING COUNT(*) >= 10;

    DECLARE @m VARCHAR(20), @t VARCHAR(22), @ratio FLOAT, @msg NVARCHAR(500);
    DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT modele, type_prevision, ratio FROM @etat WHERE ratio > @tol;
    OPEN c; FETCH NEXT FROM c INTO @m, @t, @ratio;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM pilotage.Alerte WHERE categorie = 'DERIVE_MODELE' AND message LIKE CONCAT(N'%', @m, N'%')
                         AND date_alerte > DATEADD(DAY, -14, @date))
        BEGIN
            SET @msg = CONCAT(N'Dérive du modèle ', @m, N' (', @t, N') : erreur des 30 derniers jours = ', FORMAT(@ratio, 'N2'),
                              N' x l''erreur de référence. Réentraînement conseillé.');
            INSERT INTO pilotage.Alerte (date_alerte, categorie, niveau, origine, message) VALUES (@date, 'DERIVE_MODELE', 'Attention', 'IA', @msg);
        END;
        FETCH NEXT FROM c INTO @m, @t, @ratio;
    END;
    CLOSE c; DEALLOCATE c;

    IF @afficher = 1 SELECT * FROM @etat ORDER BY modele, type_prevision;
    RETURN (SELECT COUNT(*) FROM @etat WHERE ratio > @tol);
END;
GO

/* =====================================================================================
   D. NOTIFICATIONS
   ===================================================================================== */
/* Consomme la file : chaque appel prend un lot de notifications non verrouillées (READPAST), les marque
   envoyées. Plusieurs expéditeurs peuvent tourner en parallèle sans envoyer deux fois la même. */
CREATE OR ALTER PROCEDURE pilotage.sp_EnvoyerNotifications
    @taille_lot INT = 500, @afficher BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @envoyees TABLE (id_notification BIGINT, canal VARCHAR(15), destinataire NVARCHAR(100), message NVARCHAR(500));
    WITH lot AS (
        SELECT TOP (@taille_lot) n.* FROM pilotage.Notification n WITH (UPDLOCK, READPAST, ROWLOCK)
        WHERE n.statut = 'A_ENVOYER' ORDER BY n.date_creation, n.id_notification
    )
    UPDATE lot SET statut = 'ENVOYEE', date_envoi = SYSDATETIME()
    OUTPUT inserted.id_notification, NULL, NULL, NULL INTO @envoyees;

    IF @afficher = 1
        SELECT n.id_notification, ab.canal, ab.destinataire, a.niveau, a.categorie, a.message
        FROM @envoyees e
        JOIN pilotage.Notification n ON n.id_notification = e.id_notification
        JOIN pilotage.Abonnement_Alerte ab ON ab.id_abonnement = n.id_abonnement
        JOIN pilotage.Alerte a ON a.id_alerte = n.id_alerte;
    RETURN (SELECT COUNT(*) FROM @envoyees);
END;
GO

/* =====================================================================================
   E. ORCHESTRATION
   ===================================================================================== */
/* Données manquantes : une sonde muette deux jours de suite déclenche une alerte capteur. */
CREATE OR ALTER PROCEDURE pilotage.sp_ControlerDonneesCapteurs
    @date DATE
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO pilotage.Alerte (date_alerte, categorie, niveau, origine, id_point, message)
    SELECT @date, 'DONNEE_CAPTEUR', 'Attention', 'REGLE', p.id_point,
           CONCAT(N'Sonde ', p.code, N' : données incomplètes depuis 2 jours (transmission ou capteur). Intervention à prévoir.')
    FROM terrain.Point_Surveillance p
    WHERE p.sonde_continue = 1 AND p.actif = 1
      AND (SELECT COUNT(*) FROM mesure.Mesure_Sonde s
           WHERE s.id_point = p.id_point AND s.date_mesure BETWEEN DATEADD(DAY, -1, @date) AND @date
             AND s.turbidite_ntu IS NOT NULL AND s.conductivite_us IS NOT NULL) = 0
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a WHERE a.id_point = p.id_point AND a.categorie = 'DONNEE_CAPTEUR'
                        AND a.date_alerte BETWEEN DATEADD(DAY, -3, @date) AND @date);
    RETURN @@ROWCOUNT;
END;
GO

/* Traitement quotidien : chaque étape est isolée (TRY/CATCH) et journalisée ; un échec n'arrête pas
   les étapes suivantes et le statut global devient PARTIEL. */
CREATE OR ALTER PROCEDURE pilotage.sp_TraitementQuotidien
    @date DATE = NULL, @afficher BIT = 0, @avec_notifications BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET @date = COALESCE(@date, (SELECT MAX(date_mesure) FROM mesure.Mesure_Sonde));
    DECLARE @id_exec INT, @ordre TINYINT = 0, @t0 DATETIME2(3), @n INT, @echecs INT = 0, @etape NVARCHAR(60);
    INSERT INTO audit.Execution_Traitement (date_cible, statut) VALUES (@date, 'EN_COURS');
    SET @id_exec = SCOPE_IDENTITY();

    DECLARE @etapes TABLE (ordre TINYINT, etape NVARCHAR(60));
    INSERT INTO @etapes VALUES
        (1, N'Contrôle des données capteurs'), (2, N'Dépassements de seuils'), (3, N'Détection et traçage des pollutions'),
        (4, N'Eutrophisation'), (5, N'Risque microbiologique'), (6, N'Anticipation de l''eau brute'),
        (7, N'Recommandations de dosage (consigne)'), (8, N'Maintenance prédictive'), (9, N'Évaluation des incidents'),
        (10, N'Dérive des modèles'), (11, N'Envoi des notifications');

    WHILE 1 = 1
    BEGIN
        SELECT TOP (1) @ordre = ordre, @etape = etape FROM @etapes WHERE ordre > @ordre ORDER BY ordre;
        IF @@ROWCOUNT = 0 BREAK;
        IF @ordre = 11 AND @avec_notifications = 0 CONTINUE;
        SET @t0 = SYSDATETIME(); SET @n = NULL;
        BEGIN TRY
            IF @ordre = 1  EXEC @n = pilotage.sp_ControlerDonneesCapteurs @date;
            IF @ordre = 2  EXEC @n = pilotage.sp_DetecterDepassements @date;
            IF @ordre = 3  EXEC @n = pilotage.sp_DetecterPollutions @date;
            IF @ordre = 4  EXEC @n = pilotage.sp_DetecterEutrophisation @date;
            IF @ordre = 5  EXEC @n = pilotage.sp_AlerterRisqueMicrobio @date;
            IF @ordre = 6  EXEC @n = traitement.sp_AnticiperEauBrute @date;
            IF @ordre = 7  EXEC @n = traitement.sp_RecommanderDosageRegle @date, @date;
            IF @ordre = 8  EXEC @n = traitement.sp_PlanifierMaintenance @date;
            IF @ordre = 9  EXEC @n = pilotage.sp_EvaluerIncidents @date;
            IF @ordre = 10 EXEC @n = ia.sp_SurveillerDerive @date;
            IF @ordre = 11 EXEC @n = pilotage.sp_EnvoyerNotifications;
            INSERT INTO audit.Etape_Traitement (id_execution, ordre, etape, statut, duree_ms, lignes)
            VALUES (@id_exec, @ordre, @etape, 'SUCCES', DATEDIFF(MILLISECOND, @t0, SYSDATETIME()), @n);
        END TRY
        BEGIN CATCH
            IF XACT_STATE() <> 0 ROLLBACK;
            SET @echecs += 1;
            EXEC audit.sp_JournaliserErreur;
            INSERT INTO audit.Etape_Traitement (id_execution, ordre, etape, statut, duree_ms, message)
            VALUES (@id_exec, @ordre, @etape, 'ECHEC', DATEDIFF(MILLISECOND, @t0, SYSDATETIME()), LEFT(ERROR_MESSAGE(), 1000));
        END CATCH;
    END;

    UPDATE audit.Execution_Traitement
    SET fin = SYSDATETIME(),
        statut = CASE WHEN @echecs = 0 THEN 'SUCCES' WHEN @echecs < 11 THEN 'PARTIEL' ELSE 'ECHEC' END,
        message = CONCAT(@echecs, N' étape(s) en échec')
    WHERE id_execution = @id_exec;

    IF @afficher = 1
        SELECT etape, statut, duree_ms, COALESCE(message, CONCAT(lignes, N' ligne(s)')) AS message
        FROM audit.Etape_Traitement WHERE id_execution = @id_exec ORDER BY ordre;
END;
GO

/* Rejoue le traitement quotidien jour par jour sur une période (après l'entraînement des modèles,
   pour que les décisions historiques profitent des scores IA). Les données dérivées de la période
   sont d'abord supprimées dans l'ordre des clés étrangères. */
CREATE OR ALTER PROCEDURE ia.sp_RejouerDetection
    @debut DATE, @fin DATE
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    BEGIN TRANSACTION;
        DELETE n FROM pilotage.Notification n JOIN pilotage.Alerte a ON a.id_alerte = n.id_alerte
        WHERE a.date_alerte BETWEEN @debut AND @fin AND a.origine IN ('REGLE','IA');
        DELETE iv FROM pilotage.Intervention iv
        WHERE iv.date_ouverture BETWEEN @debut AND @fin
           OR iv.id_incident IN (SELECT id_incident FROM pilotage.Incident WHERE date_detection BETWEEN @debut AND @fin)
           OR iv.id_alerte IN (SELECT id_alerte FROM pilotage.Alerte WHERE date_alerte BETWEEN @debut AND @fin AND origine IN ('REGLE','IA'));
        DELETE FROM pilotage.Alerte WHERE date_alerte BETWEEN @debut AND @fin AND origine IN ('REGLE','IA');
        DELETE pp FROM pilotage.Prevision_Propagation pp JOIN pilotage.Incident i ON i.id_incident = pp.id_incident
        WHERE i.date_detection BETWEEN @debut AND @fin;
        DELETE FROM pilotage.Incident WHERE date_detection BETWEEN @debut AND @fin;
    COMMIT;

    DECLARE @d DATE = @debut;
    WHILE @d <= @fin
    BEGIN
        EXEC pilotage.sp_TraitementQuotidien @date = @d, @afficher = 0, @avec_notifications = 0;
        SET @d = DATEADD(DAY, 1, @d);
    END;

    -- l'historique est « vécu » : alertes anciennes traitées, interventions anciennes clôturées
    UPDATE pilotage.Alerte SET traitee = 1 WHERE date_alerte < DATEADD(DAY, -10, @fin) AND traitee = 0;
    UPDATE pilotage.Intervention SET statut = 'CLOTUREE', date_cloture = DATEADD(DAY, 4, date_ouverture)
    WHERE statut <> 'CLOTUREE' AND date_ouverture < DATEADD(DAY, -14, @fin);
    DECLARE @n INT = 1;
    WHILE @n > 0 EXEC @n = pilotage.sp_EnvoyerNotifications @taille_lot = 5000;

    SELECT (SELECT COUNT(*) FROM pilotage.Incident WHERE date_detection BETWEEN @debut AND @fin) AS incidents,
           (SELECT COUNT(*) FROM pilotage.Alerte WHERE date_alerte BETWEEN @debut AND @fin) AS alertes,
           (SELECT COUNT(*) FROM pilotage.Intervention WHERE date_ouverture BETWEEN @debut AND @fin) AS interventions;
END;
GO

PRINT N'08 — Échanges IA et orchestration créés.';
GO

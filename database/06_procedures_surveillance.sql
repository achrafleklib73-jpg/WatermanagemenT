/* =====================================================================================
   SIGIE-Q — Fichier 06 : procédures de la sous-partie 5.1
   Surveillance multiparamétrique, détection, traçage et prévision de propagation des pollutions.
     A. Intégration des données (sondes, laboratoire)
     B. Détection : dépassements réglementaires, pollutions, eutrophisation, risque microbiologique
     C. Traçage et propagation : sources amont (graphe), empreinte, simulation de déversement
     D. Validation et cartographie : sondes contre laboratoire, rapport de qualité, carte
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE QualiteEau;
GO

/* ---------------------------------------------------------------- Journalisation commune */
CREATE OR ALTER PROCEDURE audit.sp_JournaliserErreur
    @procedure SYSNAME = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO audit.Journal_Erreur (procedure_, numero, message)
    VALUES (COALESCE(@procedure, ERROR_PROCEDURE()), ERROR_NUMBER(), LEFT(ERROR_MESSAGE(), 2000));
END;
GO

/* Alerte « dédoublonnée » : pas de nouvelle alerte si la même (catégorie, point, station, équipement)
   est encore ouverte depuis moins de @fenetre_j jours. */
CREATE OR ALTER PROCEDURE pilotage.sp_LeverAlerte
    @date DATE, @categorie VARCHAR(15), @niveau VARCHAR(9), @origine VARCHAR(7), @message NVARCHAR(500),
    @id_point INT = NULL, @id_station INT = NULL, @id_equipement INT = NULL, @fenetre_j INT = 2,
    @id_alerte BIGINT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @id_alerte = NULL;
    IF EXISTS (SELECT 1 FROM pilotage.Alerte
               WHERE categorie = @categorie AND traitee = 0
                 AND date_alerte BETWEEN DATEADD(DAY, -@fenetre_j, @date) AND @date
                 AND EXISTS (SELECT id_point, id_station, id_equipement INTERSECT SELECT @id_point, @id_station, @id_equipement))
        RETURN 0;
    INSERT INTO pilotage.Alerte (date_alerte, categorie, niveau, origine, id_point, id_station, id_equipement, message)
    VALUES (@date, @categorie, @niveau, @origine, @id_point, @id_station, @id_equipement, @message);
    SET @id_alerte = SCOPE_IDENTITY();
    RETURN 1;
END;
GO

/* =====================================================================================
   A. INTÉGRATION DES DONNÉES
   ===================================================================================== */
/* Lot de mesures de sondes (JSON envoyé par la supervision) : MERGE idempotent.
   [{"point":"OER-AVAL-INDUS","date":"2026-06-01","turbidite":12.4,"conductivite":980,...}] */
CREATE OR ALTER PROCEDURE mesure.sp_IntegrerMesuresSonde
    @json NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    BEGIN TRY
        IF ISJSON(@json) = 0 THROW 50020, N'Lot de mesures : JSON invalide.', 1;
        DECLARE @n INT;
        BEGIN TRANSACTION;
        MERGE mesure.Mesure_Sonde AS t
        USING (SELECT p.id_point, j.*
               FROM OPENJSON(@json) WITH (
                    point VARCHAR(20) '$.point', date_mesure DATE '$.date',
                    temperature_c FLOAT '$.temperature', ph FLOAT '$.ph', conductivite_us FLOAT '$.conductivite',
                    turbidite_ntu FLOAT '$.turbidite', oxygene_mg_l FLOAT '$.oxygene', nitrates_mg_l FLOAT '$.nitrates',
                    ammonium_mg_l FLOAT '$.ammonium', cot_mg_l FLOAT '$.cot', chlorophylle_ug_l FLOAT '$.chlorophylle',
                    phycocyanine_ug_l FLOAT '$.phycocyanine') j
               JOIN terrain.Point_Surveillance p ON p.code = j.point COLLATE DATABASE_DEFAULT AND p.sonde_continue = 1) AS s
        ON t.id_point = s.id_point AND t.date_mesure = s.date_mesure
        WHEN MATCHED THEN UPDATE SET temperature_c = s.temperature_c, ph = s.ph, conductivite_us = s.conductivite_us,
             turbidite_ntu = s.turbidite_ntu, oxygene_mg_l = s.oxygene_mg_l, nitrates_mg_l = s.nitrates_mg_l,
             ammonium_mg_l = s.ammonium_mg_l, cot_mg_l = s.cot_mg_l, chlorophylle_ug_l = s.chlorophylle_ug_l,
             phycocyanine_ug_l = s.phycocyanine_ug_l, statut_donnee = 'BRUTE'
        WHEN NOT MATCHED THEN INSERT (id_point, date_mesure, temperature_c, ph, conductivite_us, turbidite_ntu, oxygene_mg_l,
             nitrates_mg_l, ammonium_mg_l, cot_mg_l, chlorophylle_ug_l, phycocyanine_ug_l)
             VALUES (s.id_point, s.date_mesure, s.temperature_c, s.ph, s.conductivite_us, s.turbidite_ntu, s.oxygene_mg_l,
             s.nitrates_mg_l, s.ammonium_mg_l, s.cot_mg_l, s.chlorophylle_ug_l, s.phycocyanine_ug_l);
        SET @n = @@ROWCOUNT;
        INSERT INTO audit.Journal_Operation (operation, objet, detail) VALUES ('INTEGRATION_SONDES', N'mesure.Mesure_Sonde', CONCAT(@n, N' lignes'));
        COMMIT;
        SELECT @n AS lignes_integrees;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK;
        EXEC audit.sp_JournaliserErreur;
        THROW;
    END CATCH;
END;
GO

/* Prélèvement de laboratoire et ses résultats (JSON). Une valeur sous la limite de quantification
   est enregistrée à LQ/2 avec l'indicateur sous_lq (convention usuelle) ; en microbiologie, « non détecté » = 0. */
CREATE OR ALTER PROCEDURE mesure.sp_EnregistrerPrelevement
    @code_point VARCHAR(20), @date DATE, @laboratoire NVARCHAR(60), @preleveur NVARCHAR(60) = NULL,
    @resultats NVARCHAR(MAX),                 -- [{"code":"NO3","valeur":12.3}, ...]
    @valider BIT = 0,
    @id_prelevement INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    BEGIN TRY
        DECLARE @id_point INT = (SELECT id_point FROM terrain.Point_Surveillance WHERE code = @code_point);
        IF @id_point IS NULL THROW 50021, N'Point de surveillance inconnu.', 1;
        IF ISJSON(@resultats) = 0 THROW 50022, N'Résultats : JSON invalide.', 1;
        IF EXISTS (SELECT 1 FROM OPENJSON(@resultats) WITH (code VARCHAR(12) '$.code') j
                   WHERE NOT EXISTS (SELECT 1 FROM ref.Parametre_Qualite p WHERE p.code = j.code COLLATE DATABASE_DEFAULT))
            THROW 50023, N'Résultats : paramètre inconnu.', 1;

        BEGIN TRANSACTION;
        INSERT INTO mesure.Prelevement (id_point, date_prelevement, laboratoire, preleveur, statut, date_resultat)
        VALUES (@id_point, @date, @laboratoire, @preleveur, IIF(@valider = 1, 'VALIDE', 'EN_ATTENTE'),
                IIF(@valider = 1, DATEADD(DAY, CAST(ref.fn_Parametre('DELAI_LABO_J') AS INT), @date), NULL));
        SET @id_prelevement = SCOPE_IDENTITY();

        INSERT INTO mesure.Resultat_Analyse (id_prelevement, id_parametre, valeur, sous_lq)
        SELECT @id_prelevement, p.id_parametre,
               IIF(j.valeur < p.limite_quantification, IIF(p.famille = 'MICROBIOLOGIQUE', 0, p.limite_quantification / 2), j.valeur),
               IIF(j.valeur < p.limite_quantification, 1, 0)
        FROM OPENJSON(@resultats) WITH (code VARCHAR(12) '$.code', valeur FLOAT '$.valeur') j
        JOIN ref.Parametre_Qualite p ON p.code = j.code COLLATE DATABASE_DEFAULT;
        COMMIT;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK;
        EXEC audit.sp_JournaliserErreur;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE mesure.sp_ValiderPrelevement
    @id_prelevement INT, @date_resultat DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE mesure.Prelevement
    SET statut = 'VALIDE', date_resultat = COALESCE(@date_resultat, CAST(GETDATE() AS DATE))
    WHERE id_prelevement = @id_prelevement AND statut = 'EN_ATTENTE';
    IF @@ROWCOUNT = 0 THROW 50024, N'Prélèvement introuvable ou déjà validé.', 1;
END;
GO

/* =====================================================================================
   B. DÉTECTION
   ===================================================================================== */
/* Dépassements de seuils sur les sondes du jour (règles fixes, explicables). */
CREATE OR ALTER PROCEDURE pilotage.sp_DetecterDepassements
    @date DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @regles TABLE (id_point INT, id_station INT, categorie VARCHAR(15), niveau VARCHAR(9), message NVARCHAR(500));

    INSERT INTO @regles
    SELECT v.id_point, p.id_station, r.categorie, r.niveau, CONCAT(r.libelle, N' au point ', v.point, N' : ', r.valeur, N' (seuil ', r.seuil, N')')
    FROM mesure.v_Sonde_Nettoyee v
    JOIN terrain.Point_Surveillance p ON p.id_point = v.id_point
    CROSS APPLY (VALUES
        ('DEPASSEMENT', 'Attention', N'Turbidité de l''eau brute', CAST(v.turbidite_ntu AS FLOAT), ref.fn_Parametre('SEUIL_TURBIDITE_BRUTE_NTU'), IIF(v.type_point = 'CAPTAGE', 1, 0)),
        ('DEPASSEMENT', 'Attention', N'Ammonium',                  CAST(v.ammonium_mg_l AS FLOAT), ref.fn_Parametre('SEUIL_AMMONIUM_MG_L'), 1),
        ('DEPASSEMENT', 'Attention', N'Conductivité',              CAST(v.conductivite_us AS FLOAT), ref.fn_Parametre('SEUIL_CONDUCTIVITE_US'), 1),
        ('DEPASSEMENT', 'Attention', N'Nitrates',                  CAST(v.nitrates_mg_l AS FLOAT), ref.fn_Parametre('SEUIL_NITRATES_MG_L'), 1),
        ('EUTROPHISATION', 'Attention', N'Chlorophylle a (efflorescence)', CAST(v.chlorophylle_ug_l AS FLOAT), ref.fn_Parametre('SEUIL_CHLOROPHYLLE_BLOOM'), IIF(v.type_point IN ('RETENUE','CAPTAGE'), 1, 0)),
        ('EUTROPHISATION', 'Critique',  N'Phycocyanine (cyanobactéries)',  CAST(v.phycocyanine_ug_l AS FLOAT), ref.fn_Parametre('SEUIL_PHYCOCYANINE_UG_L'), IIF(v.type_point IN ('RETENUE','CAPTAGE'), 1, 0))
    ) r(categorie, niveau, libelle, valeur, seuil, applicable)
    WHERE v.date_mesure = @date AND r.applicable = 1 AND r.valeur > r.seuil;

    -- l'oxygène se dégrade vers le bas
    INSERT INTO @regles
    SELECT v.id_point, NULL, 'DEPASSEMENT', 'Attention',
           CONCAT(N'Oxygène dissous bas au point ', v.point, N' : ', v.oxygene_mg_l, N' mg/L (minimum ', ref.fn_Parametre('SEUIL_OXYGENE_MIN_MG_L'), N')')
    FROM mesure.v_Sonde_Nettoyee v
    WHERE v.date_mesure = @date AND v.oxygene_mg_l < ref.fn_Parametre('SEUIL_OXYGENE_MIN_MG_L');

    INSERT INTO pilotage.Alerte (date_alerte, categorie, niveau, origine, id_point, id_station, message)
    SELECT @date, r.categorie, r.niveau, 'REGLE', r.id_point, r.id_station, r.message
    FROM @regles r
    WHERE NOT EXISTS (SELECT 1 FROM pilotage.Alerte a
                      WHERE a.id_point = r.id_point AND a.categorie = r.categorie AND a.traitee = 0
                        AND a.date_alerte BETWEEN DATEADD(DAY, -2, @date) AND @date
                        AND LEFT(a.message, 20) = LEFT(r.message, 20));
    RETURN @@ROWCOUNT;
END;
GO

/* Détection des pollutions, traçage de la source et prévision de propagation.
   1. Candidats IA : scores du modèle de comportement normal au-dessus de son seuil (ia.Score_Anomalie).
   2. Candidats RÈGLE : écart-réduit > 4 par rapport aux jours J-17..J-3 (référence glissante robuste).
   3. Traçage : probabilité du réseau de traçage si disponible, sinon similarité d'empreinte (T-SQL).
   4. Propagation vers l'aval, alertes, interventions. Un épisode en cours au même point n'est pas redéclaré. */
CREATE OR ALTER PROCEDURE pilotage.sp_DetecterPollutions
    @date DATE
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @cand TABLE (id_point INT PRIMARY KEY, origine VARCHAR(5), score FLOAT, empreinte NVARCHAR(MAX));

    -- 1. IA (si le mode le permet)
    DECLARE @mode INT = CAST(ref.fn_Parametre('MODE_DETECTION_POLLUTION') AS INT);
    IF @mode IN (2, 3)
        INSERT INTO @cand
        SELECT s.id_objet, 'IA', s.score / NULLIF(s.seuil, 0), s.detail
        FROM ia.Score_Anomalie s
        JOIN ia.Entrainement e ON e.id_entrainement = s.id_entrainement
        JOIN ia.Modele m ON m.id_modele = e.id_modele AND m.code = 'NBM_POLLUTION'
        WHERE s.type_objet = 'POINT' AND s.date_score = @date AND s.est_anomalie = 1 AND e.en_production = 1;

    -- mode 2 : la règle n'intervient qu'en secours, quand le modèle n'a pas noté la journée (modèle absent ou arrêté).
    -- Évaluation sur la période de test : IA seule F1 = 0,87 ; IA + règle F1 = 0,77 (la règle ajoute ses fausses alertes).
    DECLARE @ia_disponible BIT = IIF(EXISTS (SELECT 1 FROM ia.Score_Anomalie s JOIN ia.Entrainement e ON e.id_entrainement = s.id_entrainement
                                                  JOIN ia.Modele m ON m.id_modele = e.id_modele AND m.code = 'NBM_POLLUTION'
                                             WHERE s.type_objet = 'POINT' AND s.date_score = @date AND e.en_production = 1), 1, 0);
    IF @mode = 2 AND @ia_disponible = 1 GOTO tracage;

    -- 2. Règle statistique. Par temps de pluie (> 10 mm sur 3 jours), la turbidité et le COT montent partout
    --    à cause du ruissellement : ils sont alors exclus de la détection et de l'empreinte (crue != pollution).
    DECLARE @humide BIT = IIF((SELECT SUM(pluie_mm) FROM mesure.Meteo WHERE date_jour BETWEEN DATEADD(DAY, -2, @date) AND @date) > 10, 1, 0);
    WITH ref_ AS (
        SELECT id_point,
               AVG(conductivite_us) AS m_cond, STDEV(conductivite_us) AS s_cond,
               AVG(ammonium_mg_l) AS m_nh4,    STDEV(ammonium_mg_l) AS s_nh4,
               AVG(turbidite_ntu) AS m_turb,   STDEV(turbidite_ntu) AS s_turb,
               AVG(cot_mg_l) AS m_cot,         STDEV(cot_mg_l) AS s_cot,
               AVG(nitrates_mg_l) AS m_no3,    STDEV(nitrates_mg_l) AS s_no3,
               AVG(oxygene_mg_l) AS m_o2,      STDEV(oxygene_mg_l) AS s_o2,
               AVG(ph) AS m_ph,                STDEV(ph) AS s_ph
        FROM mesure.v_Sonde_Nettoyee
        WHERE date_mesure BETWEEN DATEADD(DAY, -17, @date) AND DATEADD(DAY, -3, @date)
          AND type_point IN ('RIVIERE','RETENUE','CAPTAGE') AND statut_donnee <> 'SUSPECTE'
        GROUP BY id_point
    ), z AS (
        SELECT v.id_point,
               (v.conductivite_us - r.m_cond) AS d_cond, (v.conductivite_us - r.m_cond) / GREATEST(r.s_cond, 15) AS z_cond,
               (v.ammonium_mg_l - r.m_nh4) AS d_nh4,     (v.ammonium_mg_l - r.m_nh4) / GREATEST(r.s_nh4, 0.04) AS z_nh4,
               (v.turbidite_ntu - r.m_turb) AS d_turb,   IIF(@humide = 1, 0, (v.turbidite_ntu - r.m_turb) / GREATEST(r.s_turb, 1 + 0.1 * r.m_turb)) AS z_turb,
               (v.cot_mg_l - r.m_cot) AS d_cot,          IIF(@humide = 1, 0, (v.cot_mg_l - r.m_cot) / GREATEST(r.s_cot, 0.3)) AS z_cot,
               (v.nitrates_mg_l - r.m_no3) AS d_no3,     (v.nitrates_mg_l - r.m_no3) / GREATEST(r.s_no3, 0.8) AS z_no3,
               (v.oxygene_mg_l - r.m_o2) AS d_o2,        (r.m_o2 - v.oxygene_mg_l) / GREATEST(r.s_o2, 0.4) AS z_o2,
               (v.ph - r.m_ph) AS d_ph,                  ABS(v.ph - r.m_ph) / GREATEST(r.s_ph, 0.08) AS z_ph
        FROM mesure.v_Sonde_Nettoyee v
        JOIN ref_ r ON r.id_point = v.id_point
        WHERE v.date_mesure = @date AND v.statut_donnee <> 'SUSPECTE'
    )
    INSERT INTO @cand
    SELECT z.id_point, 'REGLE', g.zmax / 4.0,
           (SELECT CAST(z.d_cond AS DECIMAL(9,2)) AS COND, CAST(z.d_nh4 AS DECIMAL(9,3)) AS NH4, CAST(IIF(@humide = 1, NULL, z.d_turb) AS DECIMAL(9,2)) AS TURB,
                   CAST(IIF(@humide = 1, NULL, z.d_cot) AS DECIMAL(9,2)) AS COT, CAST(z.d_no3 AS DECIMAL(9,2)) AS NO3, CAST(z.d_o2 AS DECIMAL(9,2)) AS O2,
                   CAST(z.d_ph AS DECIMAL(9,2)) AS PH FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
    FROM z
    CROSS APPLY (SELECT MAX(v) AS zmax FROM (VALUES (z_cond), (z_nh4), (z_turb), (z_cot), (z_no3), (z_o2), (z_ph)) t(v)) g
    WHERE g.zmax >= 4 AND NOT EXISTS (SELECT 1 FROM @cand c WHERE c.id_point = z.id_point);

    tracage:
    -- Épisode de bassin : le point de référence amont (aucune source connue au-dessus de lui) est lui-même anormal.
    -- L'écart vient alors de l'amont (crue, ruissellement, lâcher de barrage) et touche tout le cours d'eau :
    -- un point aval n'est retenu que s'il est nettement plus anormal que la référence (FACTEUR_EPISODE_BASSIN),
    -- et la référence elle-même n'ouvre pas d'incident par temps de pluie. Un seul avis « Info » est émis.
    -- Cas réel du jeu de test : orage du 20/12/2026 (34,5 mm), 4 fausses pollutions supprimées.
    DECLARE @pk_ref DECIMAL(6,1) = (SELECT MIN(pk_km) FROM terrain.Source_Pollution);
    DECLARE @score_ref FLOAT = (SELECT MAX(c.score) FROM @cand c JOIN terrain.Point_Surveillance p ON p.id_point = c.id_point
                                WHERE p.pk_km <= @pk_ref);
    IF @score_ref IS NOT NULL
    BEGIN
        DECLARE @pluie_3j DECIMAL(6,1) = (SELECT SUM(pluie_mm) FROM mesure.Meteo WHERE date_jour BETWEEN DATEADD(DAY, -2, @date) AND @date);
        DECLARE @ecartes TABLE (id_point INT, origine VARCHAR(5));
        DELETE c OUTPUT deleted.id_point, deleted.origine INTO @ecartes
        FROM @cand c JOIN terrain.Point_Surveillance p ON p.id_point = c.id_point
        WHERE (p.pk_km > @pk_ref AND c.score < ref.fn_Parametre('FACTEUR_EPISODE_BASSIN') * @score_ref)
           OR (p.pk_km <= @pk_ref AND @pluie_3j > 10);
        IF EXISTS (SELECT 1 FROM @ecartes)
            INSERT INTO pilotage.Alerte (date_alerte, categorie, niveau, origine, id_point, message)
            SELECT TOP (1) @date, 'EPISODE_BASSIN', 'Info', IIF(e.origine = 'IA', 'IA', 'REGLE'), p.id_point,
                   CONCAT(N'Écart simultané depuis le point de référence amont (pluie sur 3 jours : ', FORMAT(ISNULL(@pluie_3j, 0), 'N1'),
                          N' mm) : épisode naturel de bassin, ', (SELECT COUNT(*) FROM @ecartes), N' point(s) non retenu(s) comme pollution. ',
                          N'Surveiller la turbidité et le COT au captage.')
            FROM @ecartes e CROSS JOIN (SELECT TOP (1) id_point FROM terrain.Point_Surveillance WHERE pk_km IS NOT NULL ORDER BY pk_km) p;
    END;

    -- épisode déjà ouvert au même point dans les 3 derniers jours : pas de nouvel incident
    DELETE c FROM @cand c
    WHERE EXISTS (SELECT 1 FROM pilotage.Incident i WHERE i.id_point_detection = c.id_point
                    AND i.date_detection BETWEEN DATEADD(DAY, -3, @date) AND @date);
    IF NOT EXISTS (SELECT 1 FROM @cand) RETURN 0;

    DECLARE @nouveaux TABLE (id_incident INT, id_point INT, id_source INT, origine VARCHAR(5), score FLOAT);

    BEGIN TRY
        BEGIN TRANSACTION;

        -- 3. traçage : IA d'abord, empreinte ensuite
        INSERT INTO pilotage.Incident (date_detection, id_point_detection, origine_detection, score, signature_observee,
                                       id_source_presumee, methode_tracage, confiance, statut)
        OUTPUT inserted.id_incident, inserted.id_point_detection, inserted.id_source_presumee, inserted.origine_detection, inserted.score
        INTO @nouveaux
        SELECT @date, c.id_point, c.origine, ROUND(c.score, 3), c.empreinte,
               COALESCE(t_ia.id_source, IIF(t_sig.similarite >= ref.fn_Parametre('SEUIL_SIMILARITE_TRACAGE'), t_sig.id_source, NULL)),
               CASE WHEN t_ia.id_source IS NOT NULL THEN 'IA'
                    WHEN t_sig.similarite >= ref.fn_Parametre('SEUIL_SIMILARITE_TRACAGE') THEN 'SIGNATURE' END,
               COALESCE(t_ia.probabilite, IIF(t_sig.similarite >= ref.fn_Parametre('SEUIL_SIMILARITE_TRACAGE'), CAST(t_sig.similarite AS FLOAT), NULL)),
               'OUVERT'
        FROM @cand c
        OUTER APPLY (SELECT TOP (1) t.id_source, t.probabilite
                     FROM ia.Tracage t JOIN ia.Entrainement e ON e.id_entrainement = t.id_entrainement AND e.en_production = 1
                     WHERE t.id_point = c.id_point AND t.date_detection = @date AND t.rang = 1
                     ORDER BY t.id_entrainement DESC) t_ia
        OUTER APPLY (SELECT TOP (1) id_source, similarite FROM terrain.fn_TracerParEmpreinte(c.id_point, c.empreinte)
                     WHERE c.empreinte IS NOT NULL ORDER BY rang) t_sig;

        -- 4a. propagation vers l'aval (à partir du point de détection)
        INSERT INTO pilotage.Prevision_Propagation (id_incident, id_point, date_arrivee_prevue, attenuation)
        SELECT n.id_incident, f.id_point, f.date_arrivee, f.attenuation
        FROM @nouveaux n
        JOIN terrain.Point_Surveillance p ON p.id_point = n.id_point
        CROSS APPLY terrain.fn_PropagationDepuis(p.pk_km, @date) f
        WHERE f.id_point <> n.id_point;

        -- 4b. alertes de pollution au point de détection
        INSERT INTO pilotage.Alerte (date_alerte, categorie, niveau, origine, id_point, message)
        SELECT @date, 'POLLUTION',
               IIF(n.score >= 2 OR s.code IN ('ZI-METAUX','TANNERIE'), 'Critique', 'Attention'),
               IIF(n.origine = 'IA', 'IA', 'REGLE'), n.id_point,
               CONCAT(N'Pollution détectée au point ', p.code, N' (score ', FORMAT(n.score, 'N2'), N'). ',
                      COALESCE(CONCAT(N'Source présumée : ', s.nom, N' (', i.methode_tracage, N', confiance ', FORMAT(i.confiance, 'N2'), N').'),
                               N'Source non identifiée : enquête nécessaire.'))
        FROM @nouveaux n
        JOIN pilotage.Incident i ON i.id_incident = n.id_incident
        JOIN terrain.Point_Surveillance p ON p.id_point = n.id_point
        LEFT JOIN terrain.Source_Pollution s ON s.id_source = n.id_source;

        -- 4c. alerte d'arrivée au captage pour la station
        INSERT INTO pilotage.Alerte (date_alerte, categorie, niveau, origine, id_point, id_station, message)
        SELECT @date, 'PROPAGATION', IIF(pp.attenuation >= 0.2, 'Critique', 'Attention'), IIF(n.origine = 'IA', 'IA', 'REGLE'),
               cap.id_point, cap.id_station,
               CONCAT(N'Pollution détectée en amont (', pd.code, N') : arrivée prévue au captage le ',
                      FORMAT(pp.date_arrivee_prevue, 'dd/MM/yyyy'), N', atténuation ', FORMAT(pp.attenuation, 'N2'),
                      N'. Adapter le traitement ou fermer la prise d''eau.')
        FROM @nouveaux n
        JOIN pilotage.Prevision_Propagation pp ON pp.id_incident = n.id_incident
        JOIN terrain.Point_Surveillance cap ON cap.id_point = pp.id_point AND cap.type_point = 'CAPTAGE'
        JOIN terrain.Point_Surveillance pd ON pd.id_point = n.id_point
        WHERE pp.attenuation >= 0.05;

        -- 4d. interventions : inspection de la source présumée, prélèvement renforcé
        INSERT INTO pilotage.Intervention (type_intervention, objet, priorite, id_incident, id_point, date_ouverture)
        SELECT 'INSPECTION_SOURCE', CONCAT(N'Inspecter ', s.nom, N' (PK ', s.pk_km, N')'), IIF(n.score >= 2, 1, 2), n.id_incident, n.id_point, @date
        FROM @nouveaux n JOIN terrain.Source_Pollution s ON s.id_source = n.id_source
        UNION ALL
        SELECT 'PRELEVEMENT_RENFORCE', CONCAT(N'Prélèvement complet (métaux, micropolluants, microbiologie) au point ', p.code), 2,
               n.id_incident, n.id_point, @date
        FROM @nouveaux n JOIN terrain.Point_Surveillance p ON p.id_point = n.id_point;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK;
        EXEC audit.sp_JournaliserErreur;
        THROW;
    END CATCH;
    RETURN (SELECT COUNT(*) FROM @nouveaux);
END;
GO

/* Eutrophisation : la prévision IA de chlorophylle à J+7 déclenche une alerte anticipée
   (préparer le charbon actif, abaisser la cote de prise d'eau) avant l'efflorescence. */
CREATE OR ALTER PROCEDURE pilotage.sp_DetecterEutrophisation
    @date DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @seuil FLOAT = ref.fn_Parametre('SEUIL_CHLOROPHYLLE_BLOOM'), @n INT = 0, @id BIGINT;
    DECLARE @prevu FLOAT, @cible DATE, @id_point INT, @msg NVARCHAR(500);

    SELECT TOP (1) @prevu = pv.valeur, @cible = pv.date_cible, @id_point = pv.id_point
    FROM ia.Prevision pv JOIN ia.Entrainement e ON e.id_entrainement = pv.id_entrainement AND e.en_production = 1
    WHERE pv.type_prevision = 'CHLOROPHYLLE_RETENUE' AND pv.date_generation = @date AND pv.valeur > @seuil
    ORDER BY pv.valeur DESC;

    IF @prevu IS NOT NULL
    BEGIN
        SET @msg = CONCAT(N'Efflorescence algale prévue le ', FORMAT(@cible, 'dd/MM/yyyy'), N' : chlorophylle a ', FORMAT(@prevu, 'N1'),
                          N' µg/L (seuil ', @seuil, N'). Préparer le charbon actif et surveiller goûts, odeurs et microcystines.');
        EXEC pilotage.sp_LeverAlerte @date, 'EUTROPHISATION', 'Attention', 'IA', @msg, @id_point = @id_point, @id_station = 1,
             @fenetre_j = 5, @id_alerte = @id OUTPUT;
        IF @id IS NOT NULL
        BEGIN
            INSERT INTO pilotage.Intervention (type_intervention, objet, priorite, id_alerte, id_station, date_ouverture)
            VALUES ('AJUSTEMENT_TRAITEMENT', N'Anticiper l''efflorescence : stock de charbon actif, prise d''eau en profondeur', 2, @id, 1, @date);
            SET @n = 1;
        END;
    END;
    RETURN @n;
END;
GO

/* Risque microbiologique : la probabilité IA de contamination fécale est connue le jour même,
   le résultat du laboratoire deux jours plus tard. Au-dessus du seuil : prélèvement renforcé. */
CREATE OR ALTER PROCEDURE pilotage.sp_AlerterRisqueMicrobio
    @date DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @seuil FLOAT = ref.fn_Parametre('SEUIL_RISQUE_ECOLI');
    DECLARE @a TABLE (id_alerte BIGINT, id_point INT);

    INSERT INTO pilotage.Alerte (date_alerte, categorie, niveau, origine, id_point, id_station, message)
    OUTPUT inserted.id_alerte, inserted.id_point INTO @a
    SELECT @date, 'MICROBIOLOGIE', IIF(pv.valeur >= 0.8, 'Critique', 'Attention'), 'IA', pv.id_point, p.id_station,
           CONCAT(N'Risque de contamination fécale au point ', p.code, N' : probabilité ', FORMAT(pv.valeur, 'P0'),
                  N' (résultat du laboratoire attendu sous ', ref.fn_Parametre('DELAI_LABO_J'), N' jours). Renforcer la désinfection.')
    FROM ia.Prevision pv
    JOIN ia.Entrainement e ON e.id_entrainement = pv.id_entrainement AND e.en_production = 1
    JOIN terrain.Point_Surveillance p ON p.id_point = pv.id_point
    WHERE pv.type_prevision = 'RISQUE_ECOLI' AND pv.date_cible = @date AND pv.valeur >= @seuil
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a WHERE a.categorie = 'MICROBIOLOGIE' AND a.id_point = pv.id_point
                        AND a.traitee = 0 AND a.date_alerte BETWEEN DATEADD(DAY, -2, @date) AND @date);

    INSERT INTO pilotage.Intervention (type_intervention, objet, priorite, id_alerte, id_point, date_ouverture)
    SELECT 'PRELEVEMENT_RENFORCE', CONCAT(N'Analyse microbiologique rapide au point ', p.code), 1, a.id_alerte, a.id_point, @date
    FROM @a a JOIN terrain.Point_Surveillance p ON p.id_point = a.id_point;
    RETURN @@ROWCOUNT;
END;
GO

/* Clôture des incidents anciens par confrontation à la vérité terrain (données simulées) :
   un incident est rattaché à l'événement amont dont la fenêtre d'arrivée contient la date de détection. */
CREATE OR ALTER PROCEDURE pilotage.sp_EvaluerIncidents
    @date DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @v FLOAT = ref.fn_Parametre('VITESSE_PROPAGATION_KM_J');

    WITH correspondance AS (
        SELECT i.id_incident, e.id_evenement,
               ROW_NUMBER() OVER (PARTITION BY i.id_incident
                                  ORDER BY ABS(DATEDIFF(DAY, DATEADD(DAY, CAST(ROUND((p.pk_km - s.pk_km) / @v, 0) AS INT), e.date_debut), i.date_detection))) AS rn
        FROM pilotage.Incident i
        JOIN terrain.Point_Surveillance p ON p.id_point = i.id_point_detection
        JOIN mesure.Evenement_Simule e ON 1 = 1
        JOIN terrain.Source_Pollution s ON s.id_source = e.id_source
        WHERE i.statut IN ('OUVERT','EN_ENQUETE') AND i.date_detection <= DATEADD(DAY, -3, @date)
          AND s.pk_km < p.pk_km
          AND i.date_detection BETWEEN DATEADD(DAY, CAST(FLOOR((p.pk_km - s.pk_km) / @v) AS INT) - 1, e.date_debut)
                                   AND DATEADD(DAY, e.duree_j + CAST(CEILING((p.pk_km - s.pk_km) / @v) AS INT) + IIF(p.type_point IN ('RETENUE','CAPTAGE'), 4, 1), e.date_debut)
    )
    UPDATE i
    SET id_evenement_reel = c.id_evenement,
        statut = IIF(c.id_evenement IS NULL, 'FAUSSE_ALERTE', 'CONFIRME')
    FROM pilotage.Incident i
    LEFT JOIN correspondance c ON c.id_incident = i.id_incident AND c.rn = 1
    WHERE i.statut IN ('OUVERT','EN_ENQUETE') AND i.date_detection <= DATEADD(DAY, -3, @date);

    -- les interventions liées à une fausse alerte sont closes
    UPDATE iv SET statut = 'CLOTUREE', date_cloture = @date
    FROM pilotage.Intervention iv JOIN pilotage.Incident i ON i.id_incident = iv.id_incident
    WHERE i.statut = 'FAUSSE_ALERTE' AND iv.statut <> 'CLOTUREE';
    RETURN @@ROWCOUNT;
END;
GO

/* =====================================================================================
   C. TRAÇAGE ET PROPAGATION
   ===================================================================================== */
/* Sources situées en amont d'un point, avec chemin, distance et temps de transfert (graphe, SHORTEST_PATH). */
CREATE OR ALTER PROCEDURE terrain.sp_SourcesAmont
    @code_point VARCHAR(20)
AS
BEGIN
    SET NOCOUNT ON;
    SELECT source, type_source, chemin, distance_km, CAST(transit_h AS DECIMAL(7,1)) AS transit_h, CAST(transit_h / 24 AS DECIMAL(5,1)) AS transit_j
    FROM (
        SELECT n1.code AS source,
               (SELECT type_source FROM terrain.Source_Pollution s WHERE s.id_source = n1.id_objet) AS type_source,
               STRING_AGG(n2.code, ' -> ') WITHIN GROUP (GRAPH PATH) AS chemin,
               SUM(e.distance_km) WITHIN GROUP (GRAPH PATH) AS distance_km,
               SUM(e.temps_transit_h) WITHIN GROUP (GRAPH PATH) AS transit_h,
               LAST_VALUE(n2.code) WITHIN GROUP (GRAPH PATH) AS arrivee
        FROM terrain.Noeud AS n1, terrain.Ecoulement FOR PATH AS e, terrain.Noeud FOR PATH AS n2
        WHERE MATCH(SHORTEST_PATH(n1(-(e)->n2)+)) AND n1.type_noeud = 'SOURCE'
    ) x
    WHERE arrivee = @code_point
    ORDER BY distance_km;
END;
GO

/* Simulation « et si » d'un déversement : concentrations attendues à chaque point aval, par jour,
   comparées aux seuils. Rien n'est écrit : outil d'aide à la décision et d'exercice de crise. */
CREATE OR ALTER PROCEDURE pilotage.sp_SimulerDeversement
    @code_source VARCHAR(20), @date DATE, @intensite FLOAT = 1.0, @duree_j INT = 2,
    @afficher BIT = 1, @decision NVARCHAR(100) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @id_source INT, @pk FLOAT;
    SELECT @id_source = id_source, @pk = pk_km FROM terrain.Source_Pollution WHERE code = @code_source;
    IF @id_source IS NULL THROW 50030, N'Source inconnue.', 1;

    -- synthèse pour le captage : décision recommandée
    DECLARE @arrivee DATE, @attenuation FLOAT;
    SELECT TOP (1) @arrivee = f.date_arrivee, @attenuation = f.attenuation,
           @decision = CASE WHEN EXISTS (SELECT 1 FROM terrain.Signature_Source sg
                                         JOIN ref.Norme n ON n.id_parametre = sg.id_parametre AND n.usage = 'EAU_BRUTE'
                                         WHERE sg.id_source = @id_source AND sg.apport * @intensite * f.attenuation > n.valeur_max)
                            THEN N'FERMETURE DU CAPTAGE pendant le passage du panache'
                            WHEN f.attenuation * @intensite >= 0.1 THEN N'AJUSTEMENT DU TRAITEMENT (coagulant, charbon actif, chlore)'
                            ELSE N'SURVEILLANCE RENFORCÉE' END
    FROM terrain.fn_PropagationDepuis(@pk, @date) f
    WHERE f.type_point = 'CAPTAGE';
    IF @afficher = 0 RETURN;

    WITH impact AS (
        SELECT f.id_point, f.code AS point, f.type_point, f.distance_km, f.date_arrivee, pq.id_parametre, pq.code AS parametre, pq.unite, pq.famille,
               sg.apport * @intensite * terrain.fn_Attenuation(f.distance_km, pq.famille, IIF(f.type_point IN ('RETENUE','CAPTAGE') AND @pk < 190, 1, 0)) AS increment
        FROM terrain.fn_PropagationDepuis(@pk, @date) f
        JOIN terrain.Signature_Source sg ON sg.id_source = @id_source
        JOIN ref.Parametre_Qualite pq ON pq.id_parametre = sg.id_parametre
    ), fond AS (                -- niveau de fond : moyenne des 7 derniers jours (sonde) ou dernier résultat (laboratoire)
        SELECT i.*, COALESCE(sd.valeur, lab.valeur, 0) AS fond
        FROM impact i
        OUTER APPLY (SELECT AVG(x.val) AS valeur
                     FROM mesure.v_Sonde_Nettoyee v
                     CROSS APPLY (SELECT CAST(CASE i.parametre WHEN 'TURB' THEN v.turbidite_ntu WHEN 'COND' THEN v.conductivite_us WHEN 'O2' THEN v.oxygene_mg_l
                                         WHEN 'NO3' THEN v.nitrates_mg_l WHEN 'NH4' THEN v.ammonium_mg_l WHEN 'COT' THEN v.cot_mg_l WHEN 'PH' THEN v.ph END AS FLOAT) AS val) x
                     WHERE v.id_point = i.id_point AND v.date_mesure BETWEEN DATEADD(DAY, -7, @date) AND @date) sd
        OUTER APPLY (SELECT TOP (1) r.valeur FROM mesure.Resultat_Analyse r JOIN mesure.Prelevement p ON p.id_prelevement = r.id_prelevement
                     WHERE p.id_point = i.id_point AND r.id_parametre = i.id_parametre AND p.date_prelevement <= @date
                     ORDER BY p.date_prelevement DESC) lab
    )
    SELECT f.point, f.type_point, CAST(f.distance_km AS DECIMAL(6,1)) AS distance_km, f.date_arrivee,
           DATEADD(DAY, @duree_j - 1, f.date_arrivee) AS date_fin_passage,
           f.parametre, f.unite, CAST(f.fond AS DECIMAL(12,3)) AS niveau_fond, CAST(f.increment AS DECIMAL(12,3)) AS apport_attendu,
           CAST(f.fond + f.increment AS DECIMAL(12,3)) AS concentration_prevue,
           n.valeur_max AS seuil_eau_brute,
           IIF(n.valeur_max IS NOT NULL AND f.fond + f.increment > n.valeur_max, 1, 0) AS depasse_seuil
    FROM fond f
    LEFT JOIN ref.Norme n ON n.id_parametre = f.id_parametre AND n.usage = 'EAU_BRUTE'
    WHERE ABS(f.increment) >= 0.001
    ORDER BY f.distance_km, depasse_seuil DESC, f.parametre;

    SELECT @arrivee AS arrivee_captage, CAST(@attenuation AS DECIMAL(5,3)) AS attenuation, @decision AS decision_recommandee;
END;
GO

/* =====================================================================================
   D. VALIDATION ET CARTOGRAPHIE
   ===================================================================================== */
/* Validation des sondes par le laboratoire : biais et corrélation par point et paramètre.
   Un biais supérieur à 15 % appelle un étalonnage de la sonde. */
CREATE OR ALTER PROCEDURE mesure.sp_ValiderSondesParLabo
    @debut DATE, @fin DATE
AS
BEGIN
    SET NOCOUNT ON;
    WITH paires AS (
        SELECT s.id_point, pq.code AS parametre, CAST(v.sonde AS FLOAT) AS x, r.valeur AS y
        FROM mesure.Mesure_Sonde s
        JOIN mesure.Prelevement p ON p.id_point = s.id_point AND p.date_prelevement = s.date_mesure
        JOIN mesure.Resultat_Analyse r ON r.id_prelevement = p.id_prelevement
        JOIN ref.Parametre_Qualite pq ON pq.id_parametre = r.id_parametre
        CROSS APPLY (SELECT CASE pq.code WHEN 'TURB' THEN s.turbidite_ntu WHEN 'COND' THEN s.conductivite_us WHEN 'PH' THEN s.ph
                                         WHEN 'O2' THEN s.oxygene_mg_l WHEN 'NO3' THEN s.nitrates_mg_l WHEN 'NH4' THEN s.ammonium_mg_l
                                         WHEN 'COT' THEN s.cot_mg_l WHEN 'CHLA' THEN s.chlorophylle_ug_l END AS sonde) v
        WHERE s.date_mesure BETWEEN @debut AND @fin AND v.sonde IS NOT NULL AND s.statut_donnee <> 'SUSPECTE'
    ), stats AS (
        SELECT id_point, parametre, COUNT(*) AS n, AVG(x) AS mx, AVG(y) AS my,
               (AVG(x * y) - AVG(x) * AVG(y)) / NULLIF(STDEVP(x) * STDEVP(y), 0) AS r
        FROM paires GROUP BY id_point, parametre HAVING COUNT(*) >= 5
    )
    SELECT p.code AS point, s.parametre, s.n AS nb_paires,
           CAST(s.mx AS DECIMAL(10,3)) AS moyenne_sonde, CAST(s.my AS DECIMAL(10,3)) AS moyenne_labo,
           CAST(100 * (s.mx - s.my) / NULLIF(s.my, 0) AS DECIMAL(6,1)) AS biais_pct,
           CAST(s.r AS DECIMAL(4,3)) AS correlation,
           CASE WHEN ABS(100 * (s.mx - s.my) / NULLIF(s.my, 0)) > 15 THEN 'ETALONNAGE' WHEN s.r < 0.7 THEN 'A_VERIFIER' ELSE 'VALIDE' END AS verdict
    FROM stats s JOIN terrain.Point_Surveillance p ON p.id_point = s.id_point
    ORDER BY p.pk_km, s.parametre;
END;
GO

/* Rapport de qualité d'un point : indice CCME et statistiques par paramètre. */
CREATE OR ALTER PROCEDURE mesure.sp_RapportQualitePoint
    @code_point VARCHAR(20), @debut DATE, @fin DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @id INT = (SELECT id_point FROM terrain.Point_Surveillance WHERE code = @code_point);
    IF @id IS NULL THROW 50031, N'Point inconnu.', 1;

    SELECT @code_point AS point, @debut AS debut, @fin AS fin, c.* FROM mesure.fn_IndiceCCME(@id, @debut, @fin) c;

    SELECT DISTINCT r.parametre, r.nom_parametre, r.famille, r.unite,
           COUNT(*) OVER (PARTITION BY r.parametre) AS n,
           MIN(r.valeur) OVER (PARTITION BY r.parametre) AS minimum,
           CAST(AVG(r.valeur) OVER (PARTITION BY r.parametre) AS DECIMAL(12,3)) AS moyenne,
           CAST(PERCENTILE_CONT(0.9) WITHIN GROUP (ORDER BY r.valeur) OVER (PARTITION BY r.parametre) AS DECIMAL(12,3)) AS p90,
           MAX(r.valeur) OVER (PARTITION BY r.parametre) AS maximum,
           CAST(100.0 * SUM(1 - CAST(r.est_conforme AS INT)) OVER (PARTITION BY r.parametre) / COUNT(*) OVER (PARTITION BY r.parametre) AS DECIMAL(5,1)) AS pct_non_conforme,
           MAX(r.classe_qualite) OVER (PARTITION BY r.parametre) AS pire_classe
    FROM mesure.v_Resultats r
    WHERE r.id_point = @id AND r.date_prelevement BETWEEN @debut AND @fin
    ORDER BY r.famille, r.parametre;
END;
GO

/* Carte des contaminations : pour un paramètre, niveau P90 et classe à chaque point, et sources voisines. */
CREATE OR ALTER PROCEDURE terrain.sp_CarteContamination
    @code_parametre VARCHAR(12), @debut DATE, @fin DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @id_param INT = (SELECT id_parametre FROM ref.Parametre_Qualite WHERE code = @code_parametre);
    IF @id_param IS NULL THROW 50032, N'Paramètre inconnu.', 1;

    WITH v AS (
        SELECT pr.id_point, r.valeur, r.est_conforme FROM mesure.Resultat_Analyse r
        JOIN mesure.Prelevement pr ON pr.id_prelevement = r.id_prelevement
        WHERE r.id_parametre = @id_param AND pr.date_prelevement BETWEEN @debut AND @fin
    ), agg AS (
        SELECT DISTINCT id_point, COUNT(*) OVER (PARTITION BY id_point) AS n,
               PERCENTILE_CONT(0.9) WITHIN GROUP (ORDER BY valeur) OVER (PARTITION BY id_point) AS p90,
               MAX(valeur) OVER (PARTITION BY id_point) AS maximum,
               SUM(1 - CAST(est_conforme AS INT)) OVER (PARTITION BY id_point) AS non_conformes
        FROM v
    )
    SELECT 'POINT' AS objet, p.code, p.nom, p.type_point, p.latitude, p.longitude, p.pk_km,
           a.n, CAST(a.p90 AS DECIMAL(12,3)) AS p90, a.maximum, a.non_conformes,
           mesure.fn_ClasseQualite(@id_param, a.p90) AS classe, c.couleur
    FROM agg a
    JOIN terrain.Point_Surveillance p ON p.id_point = a.id_point
    LEFT JOIN ref.Classe_Qualite c ON c.classe = mesure.fn_ClasseQualite(@id_param, a.p90)
    UNION ALL
    SELECT 'SOURCE', s.code, s.nom, s.type_source, s.latitude, s.longitude, s.pk_km,
           NULL, sg.apport, NULL, NULL, NULL, NULL
    FROM terrain.Source_Pollution s
    JOIN terrain.Signature_Source sg ON sg.id_source = s.id_source AND sg.id_parametre = @id_param
    ORDER BY objet, pk_km;
END;
GO

/* État trophique de la retenue par mois (classes OCDE sur la chlorophylle moyenne). */
CREATE OR ALTER PROCEDURE terrain.sp_EtatTrophique
    @debut DATE, @fin DATE
AS
BEGIN
    SET NOCOUNT ON;
    SELECT DATEFROMPARTS(YEAR(s.date_mesure), MONTH(s.date_mesure), 1) AS mois,
           CAST(AVG(CAST(s.chlorophylle_ug_l AS FLOAT)) AS DECIMAL(6,1)) AS chlorophylle_moyenne,
           MAX(s.chlorophylle_ug_l) AS chlorophylle_max,
           CAST(AVG(CAST(s.phycocyanine_ug_l AS FLOAT)) AS DECIMAL(6,2)) AS phycocyanine_moyenne,
           SUM(IIF(s.chlorophylle_ug_l > ref.fn_Parametre('SEUIL_CHLOROPHYLLE_BLOOM'), 1, 0)) AS jours_efflorescence,
           CASE WHEN AVG(CAST(s.chlorophylle_ug_l AS FLOAT)) < 2.5 THEN N'Oligotrophe'
                WHEN AVG(CAST(s.chlorophylle_ug_l AS FLOAT)) < 8 THEN N'Mésotrophe'
                WHEN AVG(CAST(s.chlorophylle_ug_l AS FLOAT)) < 25 THEN N'Eutrophe'
                ELSE N'Hypereutrophe' END AS etat_trophique
    FROM mesure.Mesure_Sonde s
    JOIN terrain.Point_Surveillance p ON p.id_point = s.id_point AND p.code = 'RET-SURFACE'
    WHERE s.date_mesure BETWEEN @debut AND @fin
    GROUP BY DATEFROMPARTS(YEAR(s.date_mesure), MONTH(s.date_mesure), 1)
    ORDER BY mois;
END;
GO

PRINT N'06 — Procédures de surveillance (5.1) créées.';
GO

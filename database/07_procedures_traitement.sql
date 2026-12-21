/* =====================================================================================
   SIGIE-Q — Fichier 07 : procédures de la sous-partie 5.2
   Captage, traitement et production d'eau potable : dosage, anticipation de l'eau brute
   (intégration des prévisions de 5.1), maintenance, conformité, indicateurs, traçabilité.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE QualiteEau;
GO

/* ---------------------------------------------------------------- Intégration des données d'exploitation */
CREATE OR ALTER PROCEDURE traitement.sp_EnregistrerExploitation
    @json NVARCHAR(MAX)        -- [{"station":"ST-OER","date":"2026-06-01","volume":182000,"turbidite_brute":8.4, ...}]
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    BEGIN TRY
        IF ISJSON(@json) = 0 THROW 50040, N'Exploitation : JSON invalide.', 1;
        BEGIN TRANSACTION;
        MERGE traitement.Exploitation AS t
        USING (SELECT st.id_station, j.*
               FROM OPENJSON(@json) WITH (
                    station VARCHAR(12) '$.station', date_exploitation DATE '$.date', volume INT '$.volume',
                    turbidite_brute FLOAT, ph_brut FLOAT, temperature_c FLOAT, cot_brut FLOAT, ammonium_brut FLOAT,
                    nitrates_brut FLOAT, phycocyanine_brute FLOAT, pesticides_brut_ug_l FLOAT,
                    dose_coagulant_mg_l FLOAT, dose_cap_mg_l FLOAT, dose_chlore_mg_l FLOAT, taux_denitratation_pct FLOAT,
                    turbidite_traitee FLOAT, cot_traite FLOAT, chlore_residuel_mg_l FLOAT, aluminium_ug_l FLOAT, thm_ug_l FLOAT,
                    nitrates_traite FLOAT, pesticides_traite_ug_l FLOAT, ecoli_traite INT, energie_kwh INT, cout_reactifs_dh FLOAT,
                    mode_pilotage VARCHAR(9)) j
               JOIN traitement.Station st ON st.code = j.station COLLATE DATABASE_DEFAULT) AS s
        ON t.id_station = s.id_station AND t.date_exploitation = s.date_exploitation
        WHEN MATCHED THEN UPDATE SET volume_produit_m3 = s.volume, turbidite_brute = s.turbidite_brute, ph_brut = s.ph_brut,
             temperature_c = s.temperature_c, cot_brut = s.cot_brut, ammonium_brut = s.ammonium_brut, nitrates_brut = s.nitrates_brut,
             phycocyanine_brute = s.phycocyanine_brute, pesticides_brut_ug_l = s.pesticides_brut_ug_l,
             dose_coagulant_mg_l = COALESCE(s.dose_coagulant_mg_l, 0), dose_cap_mg_l = COALESCE(s.dose_cap_mg_l, 0),
             dose_chlore_mg_l = s.dose_chlore_mg_l, taux_denitratation_pct = COALESCE(s.taux_denitratation_pct, 0),
             turbidite_traitee = s.turbidite_traitee, cot_traite = s.cot_traite, chlore_residuel_mg_l = s.chlore_residuel_mg_l,
             aluminium_ug_l = s.aluminium_ug_l, thm_ug_l = s.thm_ug_l, nitrates_traite = s.nitrates_traite,
             pesticides_traite_ug_l = s.pesticides_traite_ug_l, ecoli_traite = s.ecoli_traite, energie_kwh = s.energie_kwh,
             cout_reactifs_dh = s.cout_reactifs_dh, mode_pilotage = COALESCE(s.mode_pilotage, 'OPERATEUR')
        WHEN NOT MATCHED THEN INSERT (id_station, date_exploitation, volume_produit_m3, turbidite_brute, ph_brut, temperature_c, cot_brut,
             ammonium_brut, nitrates_brut, phycocyanine_brute, pesticides_brut_ug_l, dose_coagulant_mg_l, dose_cap_mg_l, dose_chlore_mg_l,
             taux_denitratation_pct, turbidite_traitee, cot_traite, chlore_residuel_mg_l, aluminium_ug_l, thm_ug_l, nitrates_traite,
             pesticides_traite_ug_l, ecoli_traite, energie_kwh, cout_reactifs_dh, mode_pilotage)
             VALUES (s.id_station, s.date_exploitation, s.volume, s.turbidite_brute, s.ph_brut, s.temperature_c, s.cot_brut,
             s.ammonium_brut, s.nitrates_brut, s.phycocyanine_brute, s.pesticides_brut_ug_l, COALESCE(s.dose_coagulant_mg_l, 0),
             COALESCE(s.dose_cap_mg_l, 0), s.dose_chlore_mg_l, COALESCE(s.taux_denitratation_pct, 0), s.turbidite_traitee, s.cot_traite,
             s.chlore_residuel_mg_l, s.aluminium_ug_l, s.thm_ug_l, s.nitrates_traite, s.pesticides_traite_ug_l, s.ecoli_traite,
             s.energie_kwh, s.cout_reactifs_dh, COALESCE(s.mode_pilotage, 'OPERATEUR'));
        INSERT INTO audit.Journal_Operation (operation, objet, detail) VALUES ('INTEGRATION_EXPLOITATION', N'traitement.Exploitation', CONCAT(@@ROWCOUNT, N' lignes'));
        COMMIT;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK;
        EXEC audit.sp_JournaliserErreur;
        THROW;
    END CATCH;
END;
GO

/* ---------------------------------------------------------------- Dosage */
/* Recommandation par la consigne écrite de la station (abaques) : c'est la référence que le modèle
   d'IA doit battre. Les doses sont évaluées dans le jumeau numérique avec l'eau brute du jour. */
CREATE OR ALTER PROCEDURE traitement.sp_RecommanderDosageRegle
    @debut DATE, @fin DATE
AS
BEGIN
    SET NOCOUNT ON;
    WITH regle AS (
        SELECT e.*, st.type_ressource,
               CAST(IIF(st.type_ressource = 'SURFACE', 9 + 0.18 * e.turbidite_brute + 1.0 * e.cot_brut, 0) AS DECIMAL(5,1)) AS r_coag,
               CAST(IIF(st.type_ressource = 'SURFACE' AND (e.pesticides_brut_ug_l > 0.3 OR e.phycocyanine_brute > 6), 15, 0) AS DECIMAL(5,1)) AS r_cap,
               CAST(IIF(st.type_ressource = 'SURFACE', 2.0 + IIF(e.temperature_c > 22, 0.3, 0) + IIF(e.ammonium_brut > 0.3, 1.5, 0), 1.4) AS DECIMAL(4,2)) AS r_cl,
               CAST(IIF(st.type_ressource = 'SOUTERRAINE', CASE WHEN e.nitrates_brut > 50 THEN 40 WHEN e.nitrates_brut > 45 THEN 25 ELSE 0 END, 0) AS DECIMAL(5,1)) AS r_denit
        FROM traitement.Exploitation e
        JOIN traitement.Station st ON st.id_station = e.id_station
        WHERE e.date_exploitation BETWEEN @debut AND @fin
    )
    MERGE traitement.Recommandation_Dosage AS t
    USING (SELECT r.id_station, r.date_exploitation, r.r_coag, r.r_cap, r.r_cl, r.r_denit,
                  sim.turbidite_traitee, sim.thm, sim.chlore_residuel, sim.nitrates_traite,
                  CAST(sim.cout_dh_m3 * r.volume_produit_m3 AS DECIMAL(10,2)) AS cout_prevu,
                  CAST(op.cout_dh_m3 * r.volume_produit_m3 AS DECIMAL(10,2)) AS cout_operateur
           FROM regle r
           CROSS APPLY traitement.fn_ModeleProcede(r.turbidite_brute, r.cot_brut, r.ammonium_brut, r.temperature_c, r.pesticides_brut_ug_l,
                                                   r.nitrates_brut, r.r_coag, r.r_cap, r.r_cl, r.r_denit) sim
           CROSS APPLY traitement.fn_ModeleProcede(r.turbidite_brute, r.cot_brut, r.ammonium_brut, r.temperature_c, r.pesticides_brut_ug_l,
                                                   r.nitrates_brut, r.dose_coagulant_mg_l, r.dose_cap_mg_l, r.dose_chlore_mg_l, r.taux_denitratation_pct) op
          ) AS s
    ON t.id_station = s.id_station AND t.date_cible = s.date_exploitation AND t.origine = 'REGLE'
    WHEN MATCHED THEN UPDATE SET dose_coagulant_mg_l = s.r_coag, dose_cap_mg_l = s.r_cap, dose_chlore_mg_l = s.r_cl,
         taux_denitratation_pct = s.r_denit, turbidite_prevue = s.turbidite_traitee, thm_prevu = s.thm,
         chlore_residuel_prevu = s.chlore_residuel, nitrates_prevu = s.nitrates_traite, cout_prevu_dh = s.cout_prevu, cout_operateur_dh = s.cout_operateur
    WHEN NOT MATCHED THEN INSERT (id_station, date_cible, origine, dose_coagulant_mg_l, dose_cap_mg_l, dose_chlore_mg_l, taux_denitratation_pct,
         turbidite_prevue, thm_prevu, chlore_residuel_prevu, nitrates_prevu, cout_prevu_dh, cout_operateur_dh)
         VALUES (s.id_station, s.date_exploitation, 'REGLE', s.r_coag, s.r_cap, s.r_cl, s.r_denit, s.turbidite_traitee, s.thm,
                 s.chlore_residuel, s.nitrates_traite, s.cout_prevu, s.cout_operateur);
    RETURN @@ROWCOUNT;
END;
GO

/* L'opérateur garde la décision : il applique ou rejette une recommandation (humain dans la boucle). */
CREATE OR ALTER PROCEDURE traitement.sp_DeciderRecommandation
    @id_recommandation INT, @decision VARCHAR(9), @motif NVARCHAR(200) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @decision NOT IN ('APPLIQUEE','REJETEE') THROW 50041, N'Décision attendue : APPLIQUEE ou REJETEE.', 1;
    UPDATE traitement.Recommandation_Dosage SET statut = @decision WHERE id_recommandation = @id_recommandation AND statut = 'PROPOSEE';
    IF @@ROWCOUNT = 0 THROW 50042, N'Recommandation introuvable ou déjà décidée.', 1;
    INSERT INTO audit.Journal_Operation (operation, objet, detail)
    VALUES ('DECISION_DOSAGE', CONCAT(N'Recommandation ', @id_recommandation), CONCAT(@decision, N' : ', COALESCE(@motif, N'sans motif')));
END;
GO

/* Simulation d'un réglage (curseurs du tableau de bord) : résultat attendu, coût et objectifs violés. */
CREATE OR ALTER PROCEDURE traitement.sp_SimulerTraitement
    @turbidite FLOAT, @cot FLOAT, @ammonium FLOAT, @temperature FLOAT, @pesticides FLOAT, @nitrates FLOAT,
    @dose_coagulant FLOAT, @dose_cap FLOAT, @dose_chlore FLOAT, @taux_denitratation FLOAT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SELECT m.*, v.nb_violations, v.detail AS objectifs_violes,
           CAST(6 + 3.5 * LOG(1 + @turbidite) + 0.9 * @cot AS DECIMAL(5,1)) AS dose_coagulant_optimale_theorique
    FROM traitement.fn_ModeleProcede(@turbidite, @cot, @ammonium, @temperature, @pesticides, @nitrates,
                                     @dose_coagulant, @dose_cap, @dose_chlore, @taux_denitratation) m
    CROSS APPLY traitement.fn_Violations(m.turbidite_traitee, m.chlore_residuel, m.thm, m.aluminium, m.nitrates_traite, m.pesticides_traite) v;
END;
GO

/* Bilan de l'optimisation : coût, réactifs économisés et objectifs violés, par station et origine. */
CREATE OR ALTER PROCEDURE traitement.sp_BilanOptimisation
    @debut DATE, @fin DATE
AS
BEGIN
    SET NOCOUNT ON;
    SELECT c.station, c.origine, COUNT(*) AS jours,
           CAST(AVG(c.cout_operateur_dh_m3) AS DECIMAL(8,4)) AS cout_operateur_dh_m3,
           CAST(AVG(c.cout_reco_dh_m3) AS DECIMAL(8,4)) AS cout_recommande_dh_m3,
           CAST(100 * (AVG(c.cout_operateur_dh_m3) - AVG(c.cout_reco_dh_m3)) / NULLIF(AVG(c.cout_operateur_dh_m3), 0) AS DECIMAL(6,2)) AS gain_pct,
           CAST(SUM((c.cout_operateur_dh_m3 - c.cout_reco_dh_m3) * e.volume_produit_m3) AS DECIMAL(12,0)) AS economie_dh,
           CAST(SUM((c.coag_operateur - c.coag_reco) * e.volume_produit_m3) / 1e6 AS DECIMAL(10,2)) AS coagulant_economise_t,
           CAST(SUM((c.chlore_operateur - c.chlore_reco) * e.volume_produit_m3) / 1e6 AS DECIMAL(10,2)) AS chlore_economise_t,
           SUM(IIF(c.violations_operateur > 0, 1, 0)) AS jours_hors_objectif_operateur,
           SUM(IIF(c.violations_reco > 0, 1, 0)) AS jours_hors_objectif_recommande,
           CAST(AVG(c.thm_reco) AS DECIMAL(6,1)) AS thm_moyen_recommande
    FROM traitement.v_Comparaison_Dosage c
    JOIN traitement.Exploitation e ON e.id_station = c.id_station AND e.date_exploitation = c.date_cible
    WHERE c.date_cible BETWEEN @debut AND @fin
    GROUP BY c.station, c.origine
    ORDER BY c.station, c.origine;
END;
GO

/* ---------------------------------------------------------------- Anticipation : 5.1 -> 5.2 */
/* Rassemble ce que la surveillance prévoit pour les 3 prochains jours au captage (prévisions IA de
   turbidité, COT, ammonium ; pollutions en approche ; efflorescence) et en déduit un plan de traitement.
   C'est le point de jonction entre la surveillance de la ressource et le pilotage de la station. */
CREATE OR ALTER PROCEDURE traitement.sp_AnticiperEauBrute
    @date DATE, @afficher BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @captage INT = (SELECT id_point FROM terrain.Point_Surveillance WHERE code = 'CAPTAGE-OER');
    DECLARE @plan TABLE (date_cible DATE PRIMARY KEY, turbidite FLOAT, cot FLOAT, ammonium FLOAT,
                         pollution NVARCHAR(200), attenuation FLOAT, source_critique BIT, chlorophylle FLOAT);

    INSERT INTO @plan (date_cible, turbidite, cot, ammonium)
    SELECT pv.date_cible,
           MAX(IIF(pv.type_prevision = 'TURBIDITE_CAPTAGE', pv.valeur, NULL)),
           MAX(IIF(pv.type_prevision = 'COT_CAPTAGE', pv.valeur, NULL)),
           MAX(IIF(pv.type_prevision = 'AMMONIUM_CAPTAGE', pv.valeur, NULL))
    FROM ia.Prevision pv
    JOIN ia.Entrainement e ON e.id_entrainement = pv.id_entrainement AND e.en_production = 1
    JOIN ia.Modele m ON m.id_modele = e.id_modele AND m.code = 'GRU_QUALITE'
    WHERE pv.id_point = @captage AND pv.date_generation = @date AND pv.horizon_j BETWEEN 1 AND 3
    GROUP BY pv.date_cible;

    -- pollutions en approche (incidents ouverts dont l'arrivée au captage est prévue dans 0 à 3 jours)
    MERGE @plan AS t
    USING (SELECT pp.date_arrivee_prevue AS date_cible,
                  STRING_AGG(CONCAT(COALESCE(s.code, N'source inconnue'), N' via ', p.code), N', ') AS pollution,
                  MAX(pp.attenuation) AS attenuation,
                  MAX(IIF(s.code IN ('ZI-METAUX','TANNERIE') AND pp.attenuation >= 0.1, 1, 0)) AS critique
           FROM pilotage.Prevision_Propagation pp
           JOIN pilotage.Incident i ON i.id_incident = pp.id_incident AND i.statut IN ('OUVERT','EN_ENQUETE','CONFIRME')
           JOIN terrain.Point_Surveillance p ON p.id_point = i.id_point_detection
           LEFT JOIN terrain.Source_Pollution s ON s.id_source = i.id_source_presumee
           WHERE pp.id_point = @captage AND pp.date_arrivee_prevue BETWEEN @date AND DATEADD(DAY, 3, @date)
             AND i.date_detection BETWEEN DATEADD(DAY, -5, @date) AND @date
           GROUP BY pp.date_arrivee_prevue) AS s
    ON t.date_cible = s.date_cible
    WHEN MATCHED THEN UPDATE SET pollution = s.pollution, attenuation = s.attenuation, source_critique = s.critique
    WHEN NOT MATCHED THEN INSERT (date_cible, pollution, attenuation, source_critique) VALUES (s.date_cible, s.pollution, s.attenuation, s.critique);

    UPDATE p SET chlorophylle = pv.valeur
    FROM @plan p
    CROSS APPLY (SELECT TOP (1) x.valeur FROM ia.Prevision x JOIN ia.Entrainement e ON e.id_entrainement = x.id_entrainement AND e.en_production = 1
                 WHERE x.type_prevision = 'CHLOROPHYLLE_RETENUE' AND x.date_cible = p.date_cible ORDER BY x.date_generation DESC) pv;

    -- alertes et interventions
    DECLARE @msg NVARCHAR(500), @id BIGINT, @n INT = 0, @jour DATE;
    SELECT TOP (1) @jour = date_cible,
           @msg = CONCAT(N'Eau brute dégradée attendue le ', FORMAT(date_cible, 'dd/MM'), N' : turbidité ', FORMAT(turbidite, 'N0'),
                         N' NTU, COT ', FORMAT(cot, 'N1'), N' mg/L, ammonium ', FORMAT(ammonium, 'N2'),
                         N' mg/L. Dose de coagulant conseillée : ', FORMAT(9 + 0.18 * turbidite + 1.0 * cot, 'N0'),
                         N' mg/L ; renforcer la chloration si l''ammonium dépasse 0,3 mg/L.')
    FROM @plan
    WHERE turbidite > ref.fn_Parametre('SEUIL_TURBIDITE_BRUTE_NTU') OR ammonium > 0.3
    ORDER BY date_cible;
    IF @msg IS NOT NULL
    BEGIN
        EXEC pilotage.sp_LeverAlerte @date, 'TRAITEMENT', 'Attention', 'IA', @msg, @id_point = @captage, @id_station = 1, @fenetre_j = 3, @id_alerte = @id OUTPUT;
        IF @id IS NOT NULL
        BEGIN
            INSERT INTO pilotage.Intervention (type_intervention, objet, priorite, id_alerte, id_station, date_ouverture)
            VALUES ('AJUSTEMENT_TRAITEMENT', CONCAT(N'Préparer la station pour le ', FORMAT(@jour, 'dd/MM'), N' (eau brute dégradée prévue)'), 2, @id, 1, @date);
            SET @n += 1;
        END;
    END;

    SET @msg = NULL; SET @id = NULL;
    SELECT TOP (1) @jour = date_cible,
           @msg = CONCAT(N'Panache de pollution industrielle attendu au captage le ', FORMAT(date_cible, 'dd/MM'), N' (', pollution,
                         N', atténuation ', FORMAT(attenuation, 'N2'), N') : fermer la prise d''eau pendant le passage et basculer sur les réserves.')
    FROM @plan WHERE source_critique = 1 ORDER BY date_cible;
    IF @msg IS NOT NULL
    BEGIN
        EXEC pilotage.sp_LeverAlerte @date, 'PROPAGATION', 'Critique', 'REGLE', @msg, @id_point = @captage, @id_station = 1, @fenetre_j = 3, @id_alerte = @id OUTPUT;
        IF @id IS NOT NULL
        BEGIN
            INSERT INTO pilotage.Intervention (type_intervention, objet, priorite, id_alerte, id_point, id_station, date_ouverture)
            VALUES ('FERMETURE_CAPTAGE', CONCAT(N'Fermeture préventive de la prise d''eau le ', FORMAT(@jour, 'dd/MM')), 1, @id, @captage, 1, @date);
            SET @n += 1;
        END;
    END;

    IF @afficher = 1
        SELECT date_cible, CAST(turbidite AS DECIMAL(7,1)) AS turbidite_prevue, CAST(cot AS DECIMAL(5,2)) AS cot_prevu,
               CAST(ammonium AS DECIMAL(6,3)) AS ammonium_prevu, CAST(chlorophylle AS DECIMAL(6,1)) AS chlorophylle_prevue,
               pollution AS pollution_attendue, CAST(attenuation AS DECIMAL(4,2)) AS attenuation,
               CAST(9 + 0.18 * turbidite + 1.0 * cot AS DECIMAL(5,1)) AS coagulant_conseille,
               IIF(source_critique = 1, N'Fermer le captage', IIF(chlorophylle > ref.fn_Parametre('SEUIL_CHLOROPHYLLE_BLOOM'), N'Charbon actif', N'Normal')) AS action
        FROM @plan ORDER BY date_cible;
    RETURN @n;
END;
GO

/* ---------------------------------------------------------------- Maintenance prédictive */
CREATE OR ALTER PROCEDURE traitement.sp_PlanifierMaintenance
    @date DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @a TABLE (id_alerte BIGINT, id_equipement INT, id_station INT, priorite TINYINT, objet NVARCHAR(250));

    WITH constats AS (
        -- IA : score de l'autoencodeur au-dessus du seuil
        SELECT s.id_objet AS id_equipement, 'IA' AS origine, s.score / NULLIF(s.seuil, 0) AS gravite,
               CONCAT(N'Comportement anormal détecté par l''autoencodeur (score ', FORMAT(s.score / NULLIF(s.seuil, 0), 'N1'), N' x seuil)') AS constat
        FROM ia.Score_Anomalie s
        JOIN ia.Entrainement e ON e.id_entrainement = s.id_entrainement AND e.en_production = 1
        JOIN ia.Modele m ON m.id_modele = e.id_modele AND m.code = 'AE_MAINTENANCE'
        WHERE s.type_objet = 'EQUIPEMENT' AND s.date_score = @date AND s.est_anomalie = 1
        UNION ALL
        -- règle : vibration au-dessus de la zone d'alarme ISO 10816
        SELECT m.id_equipement, 'REGLE', m.vibration_mm_s / eq.seuil_vibration_mm_s,
               CONCAT(N'Vibration ', m.vibration_mm_s, N' mm/s (zone d''alarme ', eq.seuil_vibration_mm_s, N' mm/s)')
        FROM traitement.Mesure_Equipement m
        JOIN traitement.Equipement eq ON eq.id_equipement = m.id_equipement
        WHERE m.date_mesure = @date AND m.vibration_mm_s > eq.seuil_vibration_mm_s
        UNION ALL
        -- filtres : colmatage non traité
        SELECT m.id_equipement, 'REGLE', m.perte_charge_m / ref.fn_Parametre('SEUIL_PERTE_CHARGE_M'),
               CONCAT(N'Perte de charge ', m.perte_charge_m, N' m : lavage du filtre requis')
        FROM traitement.Mesure_Equipement m
        WHERE m.date_mesure = @date AND m.perte_charge_m > ref.fn_Parametre('SEUIL_PERTE_CHARGE_M')
    ), synthese AS (
        SELECT id_equipement, MAX(gravite) AS gravite, STRING_AGG(constat, N' ; ') AS constat,
               IIF(MAX(IIF(origine = 'IA', 1, 0)) = 1, 'IA', 'REGLE') AS origine
        FROM constats GROUP BY id_equipement
    )
    INSERT INTO pilotage.Alerte (date_alerte, categorie, niveau, origine, id_station, id_equipement, message)
    OUTPUT inserted.id_alerte, inserted.id_equipement, inserted.id_station,
           IIF(inserted.niveau = 'Critique', 1, 2), LEFT(inserted.message, 250) INTO @a
    SELECT @date, 'MAINTENANCE', IIF(s.gravite >= 1.5, 'Critique', 'Attention'), s.origine, eq.id_station, eq.id_equipement,
           CONCAT(eq.code, N' — ', eq.nom, N' : ', s.constat)
    FROM synthese s
    JOIN traitement.Equipement eq ON eq.id_equipement = s.id_equipement
    WHERE NOT EXISTS (SELECT 1 FROM pilotage.Intervention iv
                      WHERE iv.id_equipement = s.id_equipement AND iv.type_intervention = 'MAINTENANCE' AND iv.statut <> 'CLOTUREE');

    INSERT INTO pilotage.Intervention (type_intervention, objet, priorite, id_alerte, id_station, id_equipement, date_ouverture)
    SELECT 'MAINTENANCE', objet, priorite, id_alerte, id_station, id_equipement, @date FROM @a;

    -- une intervention ouverte est close quand l'équipement est revenu à la normale depuis 3 jours
    UPDATE iv SET statut = 'CLOTUREE', date_cloture = @date
    FROM pilotage.Intervention iv
    WHERE iv.type_intervention = 'MAINTENANCE' AND iv.statut <> 'CLOTUREE' AND iv.date_ouverture <= DATEADD(DAY, -3, @date)
      AND NOT EXISTS (SELECT 1 FROM traitement.Mesure_Equipement m JOIN traitement.Equipement eq ON eq.id_equipement = m.id_equipement
                      WHERE m.id_equipement = iv.id_equipement AND m.date_mesure BETWEEN DATEADD(DAY, -2, @date) AND @date
                        AND (m.vibration_mm_s > eq.seuil_vibration_mm_s OR m.perte_charge_m > ref.fn_Parametre('SEUIL_PERTE_CHARGE_M')))
      AND NOT EXISTS (SELECT 1 FROM ia.Score_Anomalie s WHERE s.type_objet = 'EQUIPEMENT' AND s.id_objet = iv.id_equipement
                        AND s.date_score BETWEEN DATEADD(DAY, -2, @date) AND @date AND s.est_anomalie = 1);
    RETURN (SELECT COUNT(*) FROM @a);
END;
GO

/* ---------------------------------------------------------------- Conformité et indicateurs */
CREATE OR ALTER PROCEDURE traitement.sp_ControleConformite
    @debut DATE, @fin DATE
AS
BEGIN
    SET NOCOUNT ON;
    -- 1. lots de production
    SELECT st.code AS station, COUNT(*) AS lots, SUM(CAST(l.conforme AS INT)) AS lots_conformes,
           CAST(100.0 * SUM(CAST(l.conforme AS INT)) / COUNT(*) AS DECIMAL(5,1)) AS taux_conformite_pct,
           SUM(IIF(l.conforme = 0, l.volume_m3, 0)) AS volume_non_conforme_m3
    FROM traitement.Lot_Production l JOIN traitement.Station st ON st.id_station = l.id_station
    WHERE l.date_production BETWEEN @debut AND @fin
    GROUP BY st.code;

    -- 2. analyses réglementaires de l'eau distribuée (sorties de station et réseau)
    SELECT type_point, parametre, nom_parametre, COUNT(*) AS analyses, SUM(IIF(est_conforme = 0, 1, 0)) AS non_conformes,
           CAST(100.0 * SUM(IIF(est_conforme = 1, 1, 0)) / COUNT(*) AS DECIMAL(5,1)) AS taux_conformite_pct,
           MAX(norme_max) AS limite
    FROM mesure.v_Resultats
    WHERE usage = 'EAU_POTABLE' AND date_prelevement BETWEEN @debut AND @fin
    GROUP BY type_point, parametre, nom_parametre
    ORDER BY non_conformes DESC, type_point, parametre;

    -- 3. réseau : chlore résiduel et plaintes
    SELECT se.code AS secteur, COUNT(*) AS jours,
           SUM(IIF(m.chlore_residuel_mg_l < 0.1, 1, 0)) AS jours_chlore_insuffisant,
           SUM(IIF(m.chlore_residuel_mg_l > 1.0, 1, 0)) AS jours_chlore_excessif,
           CAST(AVG(CAST(m.chlore_residuel_mg_l AS FLOAT)) AS DECIMAL(4,2)) AS chlore_moyen,
           SUM(m.plaintes_gout_odeur) AS plaintes
    FROM reseau.Mesure_Reseau m JOIN reseau.Secteur se ON se.id_secteur = m.id_secteur
    WHERE m.date_mesure BETWEEN @debut AND @fin
    GROUP BY se.code;

    -- 4. détail des lots non conformes
    SELECT st.code AS station, l.date_production, l.volume_m3, l.motif_non_conformite
    FROM traitement.Lot_Production l JOIN traitement.Station st ON st.id_station = l.id_station
    WHERE l.conforme = 0 AND l.date_production BETWEEN @debut AND @fin
    ORDER BY l.date_production DESC;
END;
GO

CREATE OR ALTER PROCEDURE traitement.sp_IndicateursPerformance
    @debut DATE, @fin DATE
AS
BEGIN
    SET NOCOUNT ON;
    WITH prod AS (
        SELECT e.id_station, SUM(CAST(e.volume_produit_m3 AS BIGINT)) AS volume, SUM(CAST(e.energie_kwh AS BIGINT)) AS kwh,
               SUM(e.cout_reactifs_dh) AS reactifs_dh,
               SUM(e.dose_coagulant_mg_l * e.volume_produit_m3) / 1e6 AS coagulant_t,
               SUM(e.dose_cap_mg_l * e.volume_produit_m3) / 1e6 AS cap_t,
               SUM(e.dose_chlore_mg_l * e.volume_produit_m3) / 1e6 AS chlore_t,
               SUM(e.taux_denitratation_pct / 100 * e.volume_produit_m3 * ref.fn_Parametre('SEL_KG_PAR_M3_RESINE')) / 1e3 AS sel_t,
               COUNT(*) AS jours
        FROM traitement.Exploitation e WHERE e.date_exploitation BETWEEN @debut AND @fin GROUP BY e.id_station
    ), arrets AS (
        SELECT eq.id_station, COUNT(DISTINCT eq.id_equipement) AS nb_equipements,
               SUM(COALESCE(pa.duree_arret_h, 0)) AS heures_arret, COUNT(pa.id_panne) AS pannes
        FROM traitement.Equipement eq
        LEFT JOIN traitement.Panne pa ON pa.id_equipement = eq.id_equipement AND pa.date_panne BETWEEN @debut AND @fin
        GROUP BY eq.id_station
    )
    SELECT st.code AS station, p.jours, p.volume AS volume_m3,
           CAST(1.0 * p.kwh / NULLIF(p.volume, 0) AS DECIMAL(6,3)) AS kwh_par_m3,
           CAST((p.reactifs_dh + p.kwh * ref.fn_Parametre('PRIX_KWH_DH')) / NULLIF(p.volume, 0) AS DECIMAL(8,4)) AS cout_dh_m3,
           CAST(p.coagulant_t AS DECIMAL(10,1)) AS coagulant_t, CAST(p.cap_t AS DECIMAL(10,1)) AS charbon_actif_t,
           CAST(p.chlore_t AS DECIMAL(10,1)) AS chlore_t, CAST(p.sel_t AS DECIMAL(10,1)) AS sel_t,
           a.pannes,
           CAST(100 - 100.0 * a.heures_arret / NULLIF(a.nb_equipements * 24.0 * p.jours, 0) AS DECIMAL(6,2)) AS disponibilite_pct,
           CAST(1.0 * p.jours * a.nb_equipements / NULLIF(a.pannes, 0) AS DECIMAL(8,0)) AS mtbf_j
    FROM prod p
    JOIN traitement.Station st ON st.id_station = p.id_station
    JOIN arrets a ON a.id_station = p.id_station;
END;
GO

/* ---------------------------------------------------------------- Traçabilité de la ressource au robinet */
/* Pour un secteur et un jour : d'où vient l'eau (graphe), avec quels lots de production, quelle eau brute,
   et quelles pollutions ont été détectées en amont dans la semaine précédente. */
CREATE OR ALTER PROCEDURE reseau.sp_TracerEau
    @code_secteur VARCHAR(12), @date DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @id_secteur INT, @id_reservoir INT, @sejour_j INT;
    SELECT @id_secteur = se.id_secteur, @id_reservoir = se.id_reservoir, @sejour_j = CEILING(r.temps_sejour_h / 24.0)
    FROM reseau.Secteur se JOIN reseau.Reservoir r ON r.id_reservoir = se.id_reservoir WHERE se.code = @code_secteur;
    IF @id_secteur IS NULL THROW 50043, N'Secteur inconnu.', 1;
    DECLARE @date_prod DATE = DATEADD(DAY, -@sejour_j, @date);

    -- 1. chemin de l'eau, de la ressource au secteur (graphe)
    SELECT origine, chemin, CAST(distance_km AS DECIMAL(7,1)) AS distance_km, CAST(transit_h AS DECIMAL(7,1)) AS transit_h
    FROM (
        SELECT n1.code AS origine,
               STRING_AGG(n2.code, ' -> ') WITHIN GROUP (GRAPH PATH) AS chemin,
               SUM(e.distance_km) WITHIN GROUP (GRAPH PATH) AS distance_km,
               SUM(e.temps_transit_h) WITHIN GROUP (GRAPH PATH) AS transit_h,
               LAST_VALUE(n2.code) WITHIN GROUP (GRAPH PATH) AS arrivee
        FROM terrain.Noeud AS n1, terrain.Ecoulement FOR PATH AS e, terrain.Noeud FOR PATH AS n2
        WHERE MATCH(SHORTEST_PATH(n1(-(e)->n2)+)) AND n1.type_noeud = 'POINT'
          AND n1.code IN ('CAPTAGE-OER','PZ-BER-F1','PZ-BER-F2')
    ) x WHERE arrivee = @code_secteur;

    -- 2. lots de production qui alimentent le réservoir (jour de production = jour - temps de séjour)
    SELECT st.code AS station, a.part_pct AS part_du_reservoir_pct, b.date_exploitation AS date_production, b.volume_produit_m3,
           b.lot_conforme, b.motif_non_conformite, b.turbidite_brute, b.turbidite_traitee, b.chlore_residuel_mg_l, b.thm_ug_l,
           b.nitrates_traite, b.dose_coagulant_mg_l, b.dose_chlore_mg_l, b.mode_pilotage
    FROM reseau.Alimentation a
    JOIN traitement.Station st ON st.id_station = a.id_station
    JOIN traitement.v_Bilan_Production b ON b.id_station = a.id_station AND b.date_exploitation = @date_prod
    WHERE a.id_reservoir = @id_reservoir;

    -- 3. pollutions détectées en amont du captage dans les 7 jours précédant la production
    SELECT i.date_detection, i.point, i.source_presumee, i.methode_tracage, i.statut, pp.date_arrivee_prevue AS arrivee_captage, pp.attenuation
    FROM pilotage.v_Incidents i
    JOIN pilotage.Prevision_Propagation pp ON pp.id_incident = i.id_incident
    JOIN terrain.Point_Surveillance c ON c.id_point = pp.id_point AND c.type_point = 'CAPTAGE'
    WHERE i.date_detection BETWEEN DATEADD(DAY, -7, @date_prod) AND @date_prod
      AND EXISTS (SELECT 1 FROM reseau.Alimentation a WHERE a.id_reservoir = @id_reservoir AND a.id_station = c.id_station);

    -- 4. qualité mesurée dans le secteur
    SELECT q.date_mesure, q.chlore_residuel_mg_l, q.chlore_attendu, q.turbidite_ntu, q.plaintes_gout_odeur
    FROM reseau.v_Qualite_Secteur q
    WHERE q.id_secteur = @id_secteur AND q.date_mesure BETWEEN DATEADD(DAY, -3, @date) AND @date
    ORDER BY q.date_mesure;

    -- 5. analyses réglementaires au robinet témoin du secteur
    SELECT r.date_prelevement, r.parametre, r.valeur, r.unite, r.norme_max, r.est_conforme
    FROM mesure.v_Resultats r
    JOIN terrain.Point_Surveillance p ON p.id_point = r.id_point AND p.id_secteur = @id_secteur
    WHERE r.date_prelevement BETWEEN DATEADD(DAY, -14, @date) AND @date
    ORDER BY r.date_prelevement DESC, r.parametre;
END;
GO

PRINT N'07 — Procédures de traitement (5.2) créées.';
GO

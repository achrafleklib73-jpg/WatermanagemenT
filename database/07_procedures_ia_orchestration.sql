/* =====================================================================================
   SIGIE — Fichier 07 : lien avec l'IA (Python) et orchestration quotidienne
   Notions : export de jeux d'apprentissage (LAG, AVG OVER, jointures calendrier),
             import en lot par OPENJSON + MERGE, registre de modèles (JSON),
             boucle fermée IA -> alertes -> interventions,
             orchestrateur piloté par une table d'étapes (sp_executesql paramétré).
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO

/* =====================================================================================
   1. EXPORTS : jeux de données pour l'apprentissage
   ===================================================================================== */
-- Modèle 1 (MLP) : consommation quotidienne par zone
CREATE OR ALTER PROCEDURE ia.sp_Export_Consommation
AS
BEGIN
    SET NOCOUNT ON;
    WITH meteo AS (
        SELECT s.id_region, p.date_mesure, AVG(p.temperature_c) AS temp_moy, AVG(p.pluie_mm) AS pluie_moy
        FROM hydro.Pluviometrie p JOIN hydro.Station_Meteo s ON s.id_station = p.id_station
        GROUP BY s.id_region, p.date_mesure)
    SELECT c.id_zone, z.nom AS nom_zone, z.type_zone, z.besoin_ref_m3_jour, c.date_conso,
           cal.jour_semaine, cal.mois, CAST(cal.est_ferie AS INT) AS est_ferie, CAST(cal.est_ramadan AS INT) AS est_ramadan,
           CAST(m.temp_moy AS DECIMAL(5,2)) AS temp_moy, CAST(m.pluie_moy AS DECIMAL(6,2)) AS pluie_moy,
           LAG(c.volume_m3, 1) OVER (PARTITION BY c.id_zone ORDER BY c.date_conso) AS conso_j1,
           LAG(c.volume_m3, 7) OVER (PARTITION BY c.id_zone ORDER BY c.date_conso) AS conso_j7,
           AVG(c.volume_m3) OVER (PARTITION BY c.id_zone ORDER BY c.date_conso ROWS BETWEEN 7 PRECEDING AND 1 PRECEDING) AS conso_moy7,
           c.volume_m3
    FROM distrib.Consommation_Quotidienne c
    JOIN distrib.Zone_Consommation z ON z.id_zone = c.id_zone
    JOIN ref.Calendrier cal ON cal.date_jour = c.date_conso
    JOIN meteo m ON m.id_region = z.id_region AND m.date_mesure = c.date_conso
    ORDER BY c.date_conso, c.id_zone;
END;
GO

-- Modèle 2 (LSTM / GRU) : apports des barrages (pluie + neige)
CREATE OR ALTER PROCEDURE ia.sp_Export_Barrage
AS
BEGIN
    SET NOCOUNT ON;
    SELECT mb.id_barrage, b.nom AS nom_barrage, mb.date_mesure,
           CAST(ISNULL(met.pluie_moy, 0) AS DECIMAL(6,2)) AS pluie_mm, CAST(met.temp_moy AS DECIMAL(5,2)) AS temperature_c,
           ISNULL(en.epaisseur_cm, 0) AS neige_cm, en.temperature_c AS temp_montagne_c,
           mb.apport_mm3, mb.lacher_mm3, mb.evaporation_mm3, mb.volume_mm3,
           CAST(mb.volume_mm3 * 100.0 / b.capacite_mm3 AS DECIMAL(5,2)) AS taux_pct
    FROM hydro.Mesure_Barrage mb
    JOIN hydro.Barrage b ON b.id_barrage = mb.id_barrage
    OUTER APPLY (SELECT AVG(p.pluie_mm) AS pluie_moy, AVG(p.temperature_c) AS temp_moy
                 FROM hydro.Pluviometrie p JOIN hydro.Station_Meteo s ON s.id_station = p.id_station
                 WHERE s.id_region = b.id_region AND p.date_mesure = mb.date_mesure) met
    LEFT JOIN hydro.Enneigement en ON en.id_montagne = b.id_montagne AND en.date_mesure = mb.date_mesure
    ORDER BY mb.id_barrage, mb.date_mesure;
END;
GO

-- Modèle 3 (comportement normal) : mesures des secteurs + contexte (météo, calendrier).
-- La colonne fuite_reelle sert UNIQUEMENT à l'évaluation : le modèle n'apprend jamais à partir d'elle.
CREATE OR ALTER PROCEDURE ia.sp_Export_Secteurs
AS
BEGIN
    SET NOCOUNT ON;
    SELECT m.id_secteur, s.code, m.date_mesure, cal.jour_semaine, CAST(cal.est_ferie AS INT) AS est_ferie,
           CAST(cal.est_ramadan AS INT) AS est_ramadan, CAST(met.temp AS DECIMAL(5,2)) AS temperature_c,
           CAST(z.besoin_ref_m3_jour * s.part_zone_pct / 100.0 AS DECIMAL(14,2)) AS volume_ref_m3,
           s.mnf_ref_m3h, s.pression_ref_bar,
           m.volume_injecte_m3, m.volume_facture_m3, m.debit_nocturne_min_m3h, m.pression_moy_bar,
           CAST(CASE WHEN EXISTS (SELECT 1 FROM distrib.Evenement_Fuite f WHERE f.id_secteur = m.id_secteur
                                  AND m.date_mesure BETWEEN f.date_debut AND f.date_fin) THEN 1 ELSE 0 END AS INT) AS fuite_reelle
    FROM distrib.Mesure_Secteur m
    JOIN distrib.Secteur_Reseau s ON s.id_secteur = m.id_secteur
    JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
    JOIN ref.Calendrier cal ON cal.date_jour = m.date_mesure
    OUTER APPLY (SELECT AVG(p.temperature_c) AS temp FROM hydro.Pluviometrie p
                 JOIN hydro.Station_Meteo st ON st.id_station = p.id_station
                 WHERE st.id_region = z.id_region AND p.date_mesure = m.date_mesure) met
    ORDER BY m.id_secteur, m.date_mesure;
END;
GO

-- Modèle 4 (classifieur) : analyses + pluie des 3 derniers jours. Cible = contamination (coliformes > 0)
CREATE OR ALTER PROCEDURE ia.sp_Export_Qualite
AS
BEGIN
    SET NOCOUNT ON;
    SELECT a.id_analyse, a.id_point, p.code, p.type_point, a.date_prelevement,
           a.ph, a.turbidite_ntu, a.chlore_mgl, a.nitrates_mgl, a.conductivite_uscm, a.temperature_c,
           hydro.fn_PluieCumulee(p.id_region, DATEADD(DAY, -2, a.date_prelevement), a.date_prelevement) AS pluie_3j_mm,
           a.coliformes_ufc,
           CASE WHEN a.coliformes_ufc IS NULL THEN NULL WHEN a.coliformes_ufc > 0 THEN 1 ELSE 0 END AS contamine
    FROM qualite.Analyse a
    JOIN qualite.Point_Controle p ON p.id_point = a.id_point
    ORDER BY a.date_prelevement, a.id_point;
END;
GO

/* =====================================================================================
   2. IMPORTS : registre des modèles, prévisions, scores (JSON)
   ===================================================================================== */
CREATE OR ALTER PROCEDURE ia.sp_EnregistrerEntrainement
    @code_modele VARCHAR(30), @duree_s DECIMAL(8,1), @nb_epoques INT, @nb_app INT, @nb_test INT,
    @hyperparametres NVARCHAR(MAX), @metriques NVARCHAR(MAX), @fichier_modele NVARCHAR(260) = NULL,
    @en_production BIT = 1, @id_entrainement INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @id_modele INT = (SELECT id_modele FROM ia.Modele WHERE code = @code_modele);
    IF @id_modele IS NULL THROW 50100, N'Modèle inconnu dans le registre ia.Modele.', 1;
    IF ISJSON(@hyperparametres) = 0 OR ISJSON(@metriques) = 0 THROW 50101, N'Hyperparamètres et métriques doivent être du JSON valide.', 1;

    BEGIN TRANSACTION;
        IF @en_production = 1
            UPDATE ia.Entrainement SET en_production = 0 WHERE id_modele = @id_modele AND en_production = 1;
        INSERT INTO ia.Entrainement (id_modele, duree_s, nb_epoques, nb_app, nb_test, hyperparametres, metriques, fichier_modele, en_production)
        VALUES (@id_modele, @duree_s, @nb_epoques, @nb_app, @nb_test, @hyperparametres, @metriques, @fichier_modele, @en_production);
        SET @id_entrainement = SCOPE_IDENTITY();
    COMMIT TRANSACTION;
END;
GO

-- Import en lot : [{"type_prevision":"CONSOMMATION","id_objet":1,"date_cible":"2026-11-22","valeur":..}, ...]
CREATE OR ALTER PROCEDURE ia.sp_EnregistrerPrevisions
    @json NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    IF ISJSON(@json) = 0 THROW 50102, N'Le lot de prévisions n''est pas du JSON valide.', 1;

    MERGE ia.Prevision AS cible
    -- nombres lus en FLOAT puis convertis : Python peut écrire 1e-05 (notation scientifique refusée par DECIMAL)
    USING (SELECT j.type_prevision, j.id_objet, j.date_cible, j.id_entrainement,
                  CAST(j.valeur AS DECIMAL(16,4)) AS valeur, CAST(j.borne_basse AS DECIMAL(16,4)) AS borne_basse,
                  CAST(j.borne_haute AS DECIMAL(16,4)) AS borne_haute
           FROM OPENJSON(@json) WITH (
               type_prevision VARCHAR(20) '$.type_prevision', id_objet INT '$.id_objet', date_cible DATE '$.date_cible',
               valeur FLOAT '$.valeur', borne_basse FLOAT '$.borne_basse', borne_haute FLOAT '$.borne_haute',
               id_entrainement INT '$.id_entrainement') j) AS src
       ON cible.type_prevision = src.type_prevision AND cible.id_objet = src.id_objet
      AND cible.date_cible = src.date_cible AND cible.id_entrainement = src.id_entrainement
    WHEN MATCHED THEN UPDATE SET valeur = src.valeur, borne_basse = src.borne_basse, borne_haute = src.borne_haute,
                                 date_generation = SYSDATETIME()
    WHEN NOT MATCHED THEN INSERT (type_prevision, id_objet, date_cible, valeur, borne_basse, borne_haute, id_entrainement)
                          VALUES (src.type_prevision, src.id_objet, src.date_cible, src.valeur, src.borne_basse, src.borne_haute, src.id_entrainement);
    SELECT @@ROWCOUNT AS previsions_enregistrees;
END;
GO

CREATE OR ALTER PROCEDURE ia.sp_EnregistrerScoresAnomalie
    @json NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    IF ISJSON(@json) = 0 THROW 50103, N'Le lot de scores n''est pas du JSON valide.', 1;

    MERGE ia.Score_Anomalie AS cible
    USING (SELECT j.id_secteur, j.date_mesure, j.id_entrainement,
                  CAST(j.score AS DECIMAL(12,6)) AS score, CAST(j.seuil AS DECIMAL(12,6)) AS seuil
           FROM OPENJSON(@json) WITH (id_secteur INT, date_mesure DATE, score FLOAT, seuil FLOAT, id_entrainement INT) j) AS src
       ON cible.id_secteur = src.id_secteur AND cible.date_mesure = src.date_mesure AND cible.id_entrainement = src.id_entrainement
    WHEN MATCHED THEN UPDATE SET score = src.score, seuil = src.seuil
    WHEN NOT MATCHED THEN INSERT (id_secteur, date_mesure, score, seuil, id_entrainement)
                          VALUES (src.id_secteur, src.date_mesure, src.score, src.seuil, src.id_entrainement);
    SELECT @@ROWCOUNT AS scores_enregistres;
END;
GO

/* =====================================================================================
   3. BOUCLE FERMÉE : décisions automatiques à partir des sorties de l'IA
   ===================================================================================== */
-- Fuites : >= 2 jours anormaux sur les @nb_jours derniers jours -> alerte + intervention priorisée
CREATE OR ALTER PROCEDURE ia.sp_TraiterAnomalies
    @date DATE, @nb_jours INT = 7, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @nouvelles TABLE (id_alerte BIGINT, id_secteur INT, id_region INT);

    SELECT sa.id_secteur, COUNT(*) AS jours_anormaux, MAX(sa.score / sa.seuil) AS intensite,
           MIN(sa.date_mesure) AS premier_jour
    INTO #suspects
    FROM ia.Score_Anomalie sa
    JOIN ia.Entrainement e ON e.id_entrainement = sa.id_entrainement AND e.en_production = 1
    WHERE sa.date_mesure BETWEEN DATEADD(DAY, -@nb_jours + 1, @date) AND @date
      AND sa.est_anomalie = 1
      AND sa.traite = 0                    -- un jour anormal déjà pris en compte ne relance pas d'alerte après réparation
    GROUP BY sa.id_secteur
    HAVING COUNT(*) >= 2;

    BEGIN TRANSACTION;
        INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_zone, id_secteur, message)
        OUTPUT inserted.id_alerte, inserted.id_secteur, inserted.id_region INTO @nouvelles
        SELECT @date, 'FUITE_SUSPECTEE', CASE WHEN x.intensite >= 3 THEN 'Critique' ELSE 'Attention' END,
               z.id_region, z.id_zone, s.id_secteur,
               CONCAT(N'IA (modèle de comportement normal) : écart inexpliqué sur le secteur ', s.code, N' depuis le ',
                      FORMAT(x.premier_jour, 'dd/MM'), N' (', x.jours_anormaux, N' jours, intensité x',
                      CAST(x.intensite AS DECIMAL(5,1)), N'). Débit de nuit en hausse : fuite probable.')
        FROM #suspects x
        JOIN distrib.Secteur_Reseau s ON s.id_secteur = x.id_secteur
        JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
        WHERE NOT EXISTS (SELECT 1 FROM pilotage.Intervention i
                          WHERE i.id_secteur = x.id_secteur AND i.type_intervention = 'FUITE' AND i.statut <> 'Cloturee');

        INSERT INTO pilotage.Intervention (type_intervention, priorite, id_region, id_secteur, id_alerte, description, volume_perdu_estime_m3)
        SELECT 'FUITE', CASE WHEN x.intensite >= 3 THEN 1 ELSE 2 END, n.id_region, n.id_secteur, n.id_alerte,
               CONCAT(N'Recherche de fuite (corrélation acoustique) sur le secteur ', s.code, N'.'),
               CAST(ISNULL(p.surplus_m3, 0) AS DECIMAL(12,2))
        FROM @nouvelles n
        JOIN #suspects x ON x.id_secteur = n.id_secteur
        JOIN distrib.Secteur_Reseau s ON s.id_secteur = n.id_secteur
        OUTER APPLY (SELECT SUM(CASE WHEN m.debit_nocturne_min_m3h > sr.mnf_ref_m3h
                                     THEN (m.debit_nocturne_min_m3h - sr.mnf_ref_m3h) * 24 ELSE 0 END) AS surplus_m3
                     FROM distrib.Mesure_Secteur m
                     JOIN distrib.Secteur_Reseau sr ON sr.id_secteur = m.id_secteur
                     WHERE m.id_secteur = n.id_secteur AND m.date_mesure BETWEEN x.premier_jour AND @date) p;

        -- seuls les secteurs pris en charge (nouvelle alerte ou intervention déjà ouverte) consomment leurs jours anormaux
        UPDATE sa SET traite = 1
        FROM ia.Score_Anomalie sa
        JOIN #suspects x ON x.id_secteur = sa.id_secteur
        WHERE sa.date_mesure <= @date AND sa.traite = 0;
    COMMIT TRANSACTION;

    IF @afficher = 1
        SELECT i.id_intervention, s.code AS secteur, i.priorite, i.volume_perdu_estime_m3, a.message
        FROM @nouvelles n
        JOIN pilotage.Intervention i ON i.id_alerte = n.id_alerte
        JOIN pilotage.Alerte a ON a.id_alerte = n.id_alerte
        JOIN distrib.Secteur_Reseau s ON s.id_secteur = n.id_secteur;
END;
GO

-- Rejeu de la détection de fuites jour par jour (validation opérationnelle) :
-- chaque jour, le terrain clôture les interventions dont la fuite est réparée (ou introuvable), puis
-- l'IA traite les scores. Bilan final : chaque fuite réelle face à la première alerte de l'IA.
CREATE OR ALTER PROCEDURE ia.sp_RejouerDetection
    @nb_jours INT = 120, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @fin DATE = (SELECT MAX(sa.date_mesure) FROM ia.Score_Anomalie sa
                         JOIN ia.Entrainement e ON e.id_entrainement = sa.id_entrainement AND e.en_production = 1);
    DECLARE @debut DATE = DATEADD(DAY, -@nb_jours + 1, @fin), @d DATE;
    IF @fin IS NULL THROW 50104, N'Aucun score d''anomalie en production : lancer d''abord l''IA (py -3.11 -m ia.main).', 1;

    -- rejeu IDEMPOTENT : on efface les décisions « fuite » de la période (données dérivées, régénérées ci-dessous),
    -- en commençant par ce qui en dépend (affectations aux tournées, notifications)
    IF OBJECT_ID(N'pilotage.Affectation') IS NOT NULL
        DELETE af FROM pilotage.Affectation af JOIN pilotage.Intervention i ON i.id_intervention = af.id_intervention
        JOIN pilotage.Alerte a ON a.id_alerte = i.id_alerte
        WHERE a.categorie = 'FUITE_SUSPECTEE' AND a.date_concernee >= @debut;
    IF OBJECT_ID(N'pilotage.Notification') IS NOT NULL
        DELETE n FROM pilotage.Notification n JOIN pilotage.Alerte a ON a.id_alerte = n.id_alerte
        WHERE a.categorie = 'FUITE_SUSPECTEE' AND a.date_concernee >= @debut;
    DELETE i FROM pilotage.Intervention i JOIN pilotage.Alerte a ON a.id_alerte = i.id_alerte
    WHERE a.categorie = 'FUITE_SUSPECTEE' AND a.date_concernee >= @debut;
    DELETE FROM pilotage.Alerte WHERE categorie = 'FUITE_SUSPECTEE' AND date_concernee >= @debut;

    UPDATE sa SET traite = 0                              -- on repart d'un état vierge sur la période rejouée
    FROM ia.Score_Anomalie sa JOIN ia.Entrainement e ON e.id_entrainement = sa.id_entrainement AND e.en_production = 1
    WHERE sa.date_mesure >= @debut;

    SET @d = @debut;
    WHILE @d <= @fin
    BEGIN
        UPDATE i
        SET statut = 'Cloturee', date_cloture = SYSDATETIME(),
            rapport_cloture = CASE WHEN EXISTS (SELECT 1 FROM distrib.Evenement_Fuite f WHERE f.id_secteur = i.id_secteur
                                                AND a.date_concernee BETWEEN f.date_debut AND DATEADD(DAY, 1, f.date_fin))
                                   THEN CONCAT(N'Fuite confirmée et réparée (rejeu, jour ', FORMAT(@d, 'dd/MM/yyyy'), N').')
                                   ELSE N'Recherche sans résultat : fausse alerte (rejeu).' END
        FROM pilotage.Intervention i
        JOIN pilotage.Alerte a ON a.id_alerte = i.id_alerte
        WHERE i.type_intervention = 'FUITE' AND i.statut <> 'Cloturee' AND a.date_concernee < @d
          AND NOT EXISTS (SELECT 1 FROM distrib.Evenement_Fuite f
                          WHERE f.id_secteur = i.id_secteur AND DATEADD(DAY, -1, @d) BETWEEN f.date_debut AND f.date_fin);
        EXEC ia.sp_TraiterAnomalies @date = @d, @nb_jours = 7, @afficher = 0;
        SET @d = DATEADD(DAY, 1, @d);
    END;

    IF @afficher = 1
    BEGIN
        SELECT s.code AS secteur, f.date_debut, f.date_fin, DATEDIFF(DAY, f.date_debut, f.date_fin) + 1 AS duree_j,
               f.debit_m3h, MIN(a.date_concernee) AS premiere_alerte_ia,
               DATEDIFF(DAY, f.date_debut, MIN(a.date_concernee)) AS delai_detection_j,
               CASE WHEN MIN(a.date_concernee) IS NULL THEN N'Non détectée' ELSE N'Détectée' END AS resultat
        FROM distrib.Evenement_Fuite f
        JOIN distrib.Secteur_Reseau s ON s.id_secteur = f.id_secteur
        LEFT JOIN pilotage.Alerte a ON a.id_secteur = f.id_secteur AND a.categorie = 'FUITE_SUSPECTEE'
             AND a.date_concernee BETWEEN f.date_debut AND DATEADD(DAY, 1, f.date_fin)
        WHERE f.date_debut >= @debut                   -- fuites commencées pendant la période rejouée (délai mesurable)
        GROUP BY s.code, f.date_debut, f.date_fin, f.debit_m3h
        ORDER BY f.date_debut;

        SELECT COUNT(*) AS alertes_ia,
               SUM(v.vraie) AS vraies_fuites,
               COUNT(*) - SUM(v.vraie) AS fausses_alertes,
               CAST(SUM(i.volume_perdu_estime_m3) AS DECIMAL(14,0)) AS pertes_estimees_m3
        FROM pilotage.Alerte a
        LEFT JOIN pilotage.Intervention i ON i.id_alerte = a.id_alerte
        OUTER APPLY (SELECT CASE WHEN EXISTS (SELECT 1 FROM distrib.Evenement_Fuite f WHERE f.id_secteur = a.id_secteur
                                              AND a.date_concernee BETWEEN f.date_debut AND DATEADD(DAY, 1, f.date_fin))
                                 THEN 1 ELSE 0 END AS vraie) v
        WHERE a.categorie = 'FUITE_SUSPECTEE' AND a.date_concernee >= @debut;
    END;
END;
GO

-- Qualité : l'IA prédit un risque de contamination AVANT le résultat du laboratoire
CREATE OR ALTER PROCEDURE ia.sp_TraiterRisqueQualite
    @date DATE, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    -- seuil de décision APPRIS par le modèle (registre, JSON) ; à défaut, paramètre métier
    DECLARE @seuil DECIMAL(6,4) = COALESCE(
        (SELECT TOP (1) TRY_CAST(JSON_VALUE(e.metriques, '$.seuil_decision') AS DECIMAL(6,4))
         FROM ia.Entrainement e JOIN ia.Modele m ON m.id_modele = e.id_modele
         WHERE m.code = 'MLP_QUALITE' AND e.en_production = 1 ORDER BY e.id_entrainement DESC),
        ref.fn_Param('SEUIL_RISQUE_QUALITE'));

    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_point, message)
    SELECT pr.date_cible, 'QUALITE', 'Attention', p.id_region, p.id_point,
           CONCAT(N'IA : risque de contamination de ', CAST(pr.valeur * 100 AS DECIMAL(5,1)), N' % au point ', p.code,
                  N' (seuil appris ', CAST(@seuil * 100 AS DECIMAL(5,1)), N' %, résultat du laboratoire en attente). Rechloration préventive recommandée.')
    FROM ia.Prevision pr
    JOIN ia.Entrainement e ON e.id_entrainement = pr.id_entrainement AND e.en_production = 1
    JOIN qualite.Point_Controle p ON p.id_point = pr.id_objet
    JOIN qualite.Analyse a ON a.id_point = pr.id_objet AND a.date_prelevement = pr.date_cible AND a.statut = 'EN_ATTENTE_LABO'
    WHERE pr.type_prevision = 'RISQUE_QUALITE' AND pr.valeur >= @seuil
      AND pr.date_cible > DATEADD(DAY, -3, @date)
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte al WHERE al.id_point = p.id_point AND al.categorie = 'QUALITE'
                      AND al.date_concernee = pr.date_cible);

    IF @afficher = 1
        SELECT p.code AS point_controle, pr.date_cible, CAST(pr.valeur AS DECIMAL(5,3)) AS probabilite_contamination, a.statut
        FROM ia.Prevision pr
        JOIN ia.Entrainement e ON e.id_entrainement = pr.id_entrainement AND e.en_production = 1
        JOIN qualite.Point_Controle p ON p.id_point = pr.id_objet
        LEFT JOIN qualite.Analyse a ON a.id_point = pr.id_objet AND a.date_prelevement = pr.date_cible
        WHERE pr.type_prevision = 'RISQUE_QUALITE' AND pr.date_cible > DATEADD(DAY, -3, @date)
        ORDER BY pr.valeur DESC;
END;
GO

/* =====================================================================================
   4. ORCHESTRATION : traitement quotidien (à planifier chaque nuit)
      Les étapes sont des DONNÉES : on ajoute / désactive une étape sans modifier le code.
   ===================================================================================== */
IF OBJECT_ID(N'audit.Etape_Traitement') IS NOT NULL DROP TABLE audit.Etape_Traitement;
CREATE TABLE audit.Etape_Traitement (
    ordre     INT NOT NULL CONSTRAINT PK_Etape PRIMARY KEY,
    libelle   NVARCHAR(100) NOT NULL,
    commande  NVARCHAR(MAX) NOT NULL,             -- lot T-SQL ; paramètre disponible : @d (DATE)
    active    BIT NOT NULL CONSTRAINT DF_Etape_Active DEFAULT 1
);
GO
INSERT INTO audit.Etape_Traitement (ordre, libelle, commande) VALUES
(10, N'Contrôle de la qualité des données',   N'EXEC audit.sp_ControleQualiteDonnees @date_fin = @d, @nb_jours = 30, @afficher = 0;'),
(20, N'Détection des alertes',                N'EXEC pilotage.sp_GenererAlertes @date = @d, @afficher = 0;'),
(30, N'Plan de rationnement par région',      N'DECLARE @r INT = (SELECT MIN(id_region) FROM ref.Region);
WHILE @r IS NOT NULL BEGIN EXEC pilotage.sp_PlanRationnement @id_region = @r, @date = @d, @afficher = 0;
SET @r = (SELECT MIN(id_region) FROM ref.Region WHERE id_region > @r); END;'),
(40, N'Planification du dessalement (J+1)',   N'DECLARE @r INT = (SELECT MIN(id_region) FROM ref.Region), @v DECIMAL(14,2), @c DECIMAL(16,2), @j DATE = DATEADD(DAY, 1, @d);
WHILE @r IS NOT NULL BEGIN EXEC pilotage.sp_PlanifierDessalement @id_region = @r, @date_cible = @j,
     @volume_recommande_m3 = @v OUTPUT, @cout_estime_dh = @c OUTPUT, @afficher = 0;
SET @r = (SELECT MIN(id_region) FROM ref.Region WHERE id_region > @r); END;'),
(50, N'IA : traitement des fuites détectées', N'EXEC ia.sp_TraiterAnomalies @date = @d, @nb_jours = 7, @afficher = 0;'),
(60, N'IA : risque de contamination',         N'EXEC ia.sp_TraiterRisqueQualite @date = @d, @afficher = 0;'),
(70, N'Calcul des indicateurs (KPI)',          N'EXEC pilotage.sp_CalculerKPI @date = @d;');
GO

CREATE OR ALTER PROCEDURE pilotage.sp_TraitementQuotidien
    @date DATE = NULL, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET @date = ISNULL(@date, (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage));
    DECLARE @lot UNIQUEIDENTIFIER = NEWID(), @ordre INT, @libelle NVARCHAR(100), @cmd NVARCHAR(MAX), @id_exec BIGINT;

    DECLARE cur_etapes CURSOR LOCAL FAST_FORWARD FOR
        SELECT ordre, libelle, commande FROM audit.Etape_Traitement WHERE active = 1 ORDER BY ordre;
    OPEN cur_etapes;
    FETCH NEXT FROM cur_etapes INTO @ordre, @libelle, @cmd;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        INSERT INTO audit.Execution_Traitement (id_lot, etape, debut, statut) VALUES (@lot, @libelle, SYSDATETIME(), 'EN_COURS');
        SET @id_exec = SCOPE_IDENTITY();
        BEGIN TRY
            EXEC sp_executesql @cmd, N'@d DATE', @d = @date;          -- SQL dynamique PARAMÉTRÉ (pas d'injection)
            UPDATE audit.Execution_Traitement SET fin = SYSDATETIME(), statut = 'SUCCES' WHERE id_execution = @id_exec;
        END TRY
        BEGIN CATCH
            -- on n'annule que si la transaction est condamnée : une transaction de l'appelant reste intacte
            IF XACT_STATE() = -1 ROLLBACK TRANSACTION;
            UPDATE audit.Execution_Traitement SET fin = SYSDATETIME(), statut = 'ECHEC', message = LEFT(ERROR_MESSAGE(), 1000)
            WHERE id_execution = @id_exec;
            EXEC audit.sp_LogErreur @contexte = @libelle;           -- une étape en échec n'arrête pas les suivantes
        END CATCH;
        FETCH NEXT FROM cur_etapes INTO @ordre, @libelle, @cmd;
    END;
    CLOSE cur_etapes;
    DEALLOCATE cur_etapes;

    IF @afficher = 1
        SELECT etape, statut, duree_ms, message FROM audit.Execution_Traitement WHERE id_lot = @lot ORDER BY id_execution;
END;
GO
PRINT N'07 — Procédures IA et orchestration créées.';
GO

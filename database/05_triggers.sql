/* =====================================================================================
   SIGIE — Fichier 05 : triggers (surveillance automatique et intégrité métier)
   Notions : AFTER INSERT / UPDATE, INSTEAD OF DELETE, tables inserted/deleted,
             INSERT ... OUTPUT INTO, seuils lus dans ref.Parametre, anti-doublons.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO

-- T1. Barrage : niveau bas / critique + déversement (barrage plein, crue)
CREATE OR ALTER TRIGGER hydro.trg_MesureBarrage_Alerte
ON hydro.Mesure_Barrage
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_barrage, message)
    SELECT i.date_mesure, x.categorie,
           CASE x.categorie WHEN 'NIVEAU_CRITIQUE' THEN 'Critique' ELSE 'Attention' END,
           b.id_region, b.id_barrage,
           CONCAT(N'Barrage ', b.nom, N' : taux de remplissage ', t.taux, N' % (seuil ',
                  CASE x.categorie WHEN 'NIVEAU_CRITIQUE' THEN b.seuil_critique_pct ELSE b.seuil_alerte_pct END, N' %)')
    FROM inserted i
    JOIN hydro.Barrage b ON b.id_barrage = i.id_barrage
    CROSS APPLY (SELECT CAST(i.volume_mm3 * 100.0 / b.capacite_mm3 AS DECIMAL(5,2)) AS taux) t
    CROSS APPLY (SELECT CASE WHEN t.taux < b.seuil_critique_pct THEN 'NIVEAU_CRITIQUE' ELSE 'NIVEAU_BAS' END AS categorie) x
    WHERE t.taux < b.seuil_alerte_pct
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a
                      WHERE a.id_barrage = b.id_barrage AND a.categorie = x.categorie AND a.traitee = 0);

    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_barrage, message)
    SELECT i.date_mesure, 'DEVERSEMENT', 'Critique', b.id_region, b.id_barrage,
           CONCAT(N'Barrage ', b.nom, N' plein : ', i.deversement_mm3,
                  N' Mm³ évacués. Prévenir les communes en aval (risque d''inondation).')
    FROM inserted i
    JOIN hydro.Barrage b ON b.id_barrage = i.id_barrage
    WHERE i.deversement_mm3 > 0
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a
                      WHERE a.id_barrage = b.id_barrage AND a.categorie = 'DEVERSEMENT' AND a.traitee = 0);
END;
GO

-- T2. INSTEAD OF DELETE : l'historique des barrages est une donnée réglementaire, on ne le supprime pas
CREATE OR ALTER TRIGGER hydro.trg_MesureBarrage_ProtegerHistorique
ON hydro.Mesure_Barrage
INSTEAD OF DELETE
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO audit.Journal_Operation (operation, details)
    SELECT 'SUPPRESSION_REFUSEE', CONCAT(N'Tentative de suppression de ', COUNT(*), N' mesure(s) de barrage')
    FROM deleted
    HAVING COUNT(*) > 0;
    RAISERROR (N'Suppression interdite : l''historique des barrages est protégé (voir audit.Journal_Operation).', 10, 1);
END;
GO

-- T3. Pluie : fortes pluies => risque de crue
CREATE OR ALTER TRIGGER hydro.trg_Pluviometrie_Crue
ON hydro.Pluviometrie
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @seuil DECIMAL(6,2) = ref.fn_Param('SEUIL_CRUE_MM'),
            @seuil_crit DECIMAL(6,2) = ref.fn_Param('SEUIL_CRUE_CRITIQUE_MM');

    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, message)
    SELECT i.date_mesure, 'CRUE',
           CASE WHEN MAX(i.pluie_mm) >= @seuil_crit THEN 'Critique' ELSE 'Attention' END,
           s.id_region,
           CONCAT(N'Fortes pluies (', r.nom, N') : jusqu''à ', MAX(i.pluie_mm),
                  N' mm en 24 h. Surveiller les oueds et préparer les lâchers préventifs.')
    FROM inserted i
    JOIN hydro.Station_Meteo s ON s.id_station = i.id_station
    JOIN ref.Region r ON r.id_region = s.id_region
    WHERE i.pluie_mm >= @seuil
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a
                      WHERE a.categorie = 'CRUE' AND a.id_region = s.id_region AND a.date_concernee = i.date_mesure)
    GROUP BY i.date_mesure, s.id_region, r.nom;
END;
GO

-- T4. Consommation au-dessus du quota (fuite, gaspillage, non-respect du rationnement)
CREATE OR ALTER TRIGGER distrib.trg_Consommation_Surconsommation
ON distrib.Consommation_Quotidienne
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @seuil DECIMAL(6,2) = ref.fn_Param('SEUIL_SURCONSO_PCT') / 100.0,
            @seuil_crit DECIMAL(6,2) = ref.fn_Param('SEUIL_SURCONSO_CRITIQUE_PCT') / 100.0;

    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_zone, message)
    SELECT i.date_conso, 'SURCONSOMMATION',
           CASE WHEN i.volume_m3 > z.besoin_ref_m3_jour * z.coef_restriction * @seuil_crit THEN 'Critique' ELSE 'Attention' END,
           z.id_region, z.id_zone,
           CONCAT(N'Zone ', z.nom, N' : ', FORMAT(i.volume_m3, 'N0', 'fr-FR'), N' m³ consommés pour un quota de ',
                  FORMAT(z.besoin_ref_m3_jour * z.coef_restriction, 'N0', 'fr-FR'), N' m³. Vérifier fuites / gaspillage.')
    FROM inserted i
    JOIN distrib.Zone_Consommation z ON z.id_zone = i.id_zone
    WHERE i.volume_m3 > z.besoin_ref_m3_jour * z.coef_restriction * @seuil
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a
                      WHERE a.id_zone = z.id_zone AND a.categorie = 'SURCONSOMMATION' AND a.traitee = 0
                        AND a.date_concernee > DATEADD(DAY, -7, i.date_conso));
END;
GO

-- T5. Nappe : met à jour le niveau courant et alerte si la profondeur critique est atteinte
CREATE OR ALTER TRIGGER hydro.trg_MesureNappe_Suivi
ON hydro.Mesure_Nappe
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE n SET profondeur_actuelle_m = d.profondeur_m
    FROM hydro.Nappe n
    JOIN (SELECT id_nappe, profondeur_m,
                 ROW_NUMBER() OVER (PARTITION BY id_nappe ORDER BY date_mesure DESC) AS rn
          FROM inserted) d ON d.id_nappe = n.id_nappe AND d.rn = 1;

    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_nappe, message)
    SELECT i.date_mesure, 'NAPPE_SUREXPLOITEE', 'Critique', n.id_region, n.id_nappe,
           CONCAT(n.nom, N' : niveau d''eau à ', CAST(i.profondeur_m AS DECIMAL(7,2)),
                  N' m de profondeur (seuil critique ', n.profondeur_critique_m, N' m). Limiter les forages.')
    FROM inserted i
    JOIN hydro.Nappe n ON n.id_nappe = i.id_nappe
    WHERE i.profondeur_m >= n.profondeur_critique_m
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a
                      WHERE a.id_nappe = n.id_nappe AND a.categorie = 'NAPPE_SUREXPLOITEE' AND a.niveau = 'Critique' AND a.traitee = 0);
END;
GO

-- T6. Qualité : calcule la conformité, alerte, et ouvre une intervention en cas de contamination
CREATE OR ALTER TRIGGER qualite.trg_Analyse_Conformite
ON qualite.Analyse
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @eval TABLE (id_analyse BIGINT PRIMARY KEY, id_point INT, date_prelevement DATE,
                         nc NVARCHAR(200), coliformes INT, deja_non_conforme BIT);
    DECLARE @alertes TABLE (id_alerte BIGINT, id_point INT, id_region INT, niveau VARCHAR(10));

    INSERT INTO @eval
    SELECT i.id_analyse, i.id_point, i.date_prelevement,
           qualite.fn_NonConformites(i.ph, i.turbidite_ntu, i.chlore_mgl, i.nitrates_mgl, i.conductivite_uscm, i.coliformes_ufc),
           i.coliformes_ufc,
           CASE WHEN d.statut = 'NON_CONFORME' THEN 1 ELSE 0 END
    FROM inserted i
    LEFT JOIN deleted d ON d.id_analyse = i.id_analyse;

    UPDATE a
    SET statut = CASE WHEN e.nc IS NOT NULL THEN 'NON_CONFORME'
                      WHEN e.coliformes IS NULL THEN 'EN_ATTENTE_LABO'
                      ELSE 'CONFORME' END,
        non_conformites = e.nc
    FROM qualite.Analyse a
    JOIN @eval e ON e.id_analyse = a.id_analyse;

    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_point, message)
    OUTPUT inserted.id_alerte, inserted.id_point, inserted.id_region, inserted.niveau INTO @alertes
    SELECT e.date_prelevement, 'QUALITE',
           CASE WHEN e.coliformes > 0 OR e.nc LIKE N'%Nitrates%' THEN 'Critique' ELSE 'Attention' END,
           p.id_region, p.id_point,
           LEFT(CONCAT(N'Eau non conforme au point ', p.code, N' (', p.nom, N') : ', e.nc), 400)
    FROM @eval e
    JOIN qualite.Point_Controle p ON p.id_point = e.id_point
    WHERE e.nc IS NOT NULL AND e.deja_non_conforme = 0
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a
                      WHERE a.id_point = e.id_point AND a.categorie = 'QUALITE' AND a.traitee = 0
                        AND a.date_concernee = e.date_prelevement);

    -- contamination bactérienne : intervention urgente (purge, rechloration, information des usagers)
    INSERT INTO pilotage.Intervention (type_intervention, priorite, id_region, id_point, id_alerte, description)
    SELECT 'QUALITE', 1, a.id_region, a.id_point, a.id_alerte,
           N'Contamination bactérienne : purge du réseau, rechloration, analyse de contrôle sous 24 h.'
    FROM @alertes a
    JOIN @eval e ON e.id_point = a.id_point
    WHERE e.coliformes > 0;
END;
GO

-- T7. Station d'épuration proche de la saturation (rejets d'eaux non traitées)
CREATE OR ALTER TRIGGER assain.trg_TraitementSTEP_Saturation
ON assain.Traitement_STEP
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @seuil DECIMAL(6,2) = ref.fn_Param('STEP_SATURATION_PCT') / 100.0;
    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_zone, message)
    SELECT i.date_traitement, 'STEP_SATURATION',
           CASE WHEN i.volume_entrant_m3 > s.capacite_m3_jour THEN 'Critique' ELSE 'Attention' END,
           z.id_region, z.id_zone,
           CONCAT(s.nom, N' chargée à ', CAST(i.volume_entrant_m3 * 100.0 / s.capacite_m3_jour AS DECIMAL(5,1)),
                  N' % de sa capacité (', FORMAT(i.volume_entrant_m3 - i.volume_traite_m3, 'N0', 'fr-FR'), N' m³ non traités).')
    FROM inserted i
    JOIN assain.Station_Epuration s ON s.id_step = i.id_step
    JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
    WHERE i.volume_entrant_m3 > s.capacite_m3_jour * @seuil
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a
                      WHERE a.id_zone = z.id_zone AND a.categorie = 'STEP_SATURATION' AND a.traitee = 0
                        AND a.date_concernee > DATEADD(DAY, -7, i.date_traitement));
END;
GO

-- T8. Cycle de vie d'une intervention : pas de réouverture ; la clôture traite l'alerte liée
CREATE OR ALTER TRIGGER pilotage.trg_Intervention_Cycle
ON pilotage.Intervention
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted i JOIN deleted d ON d.id_intervention = i.id_intervention
               WHERE d.statut = 'Cloturee' AND i.statut <> 'Cloturee')
        THROW 50080, N'Une intervention clôturée ne peut pas être rouverte : créer une nouvelle intervention.', 1;

    UPDATE a SET traitee = 1
    FROM pilotage.Alerte a
    JOIN inserted i ON i.id_alerte = a.id_alerte
    JOIN deleted d ON d.id_intervention = i.id_intervention
    WHERE i.statut = 'Cloturee' AND d.statut <> 'Cloturee';

    INSERT INTO audit.Journal_Operation (operation, details)
    SELECT 'INTERVENTION_' + UPPER(i.statut),
           CONCAT(N'Intervention ', i.id_intervention, N' (', i.type_intervention, N') : ', d.statut, N' -> ', i.statut)
    FROM inserted i
    JOIN deleted d ON d.id_intervention = i.id_intervention
    WHERE i.statut <> d.statut;
END;
GO
PRINT N'05 — Triggers créés.';
GO

/* =====================================================================================
   SIGIE-Q — Fichier 05 : déclencheurs
   Tous les déclencheurs sont ensemblistes (aucun curseur) : un INSERT de 10 000 lignes est traité
   en une seule passe. Pendant le chargement initial (fichier 10), SESSION_CONTEXT('chargement_masse') = 1
   coupe la génération d'alertes ; les calculs sont alors faits en lot à la fin du chargement.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE QualiteEau;
GO

/* ---------------------------------------------------------------- Résultats de laboratoire */
/* Calcule la conformité et la classe de qualité ; lève une alerte pour chaque non-conformité
   de l'eau distribuée (critique si microbiologie, métal ou nitrates) et chaque dépassement en ressource. */
CREATE OR ALTER TRIGGER mesure.trg_Resultat_Conformite
ON mesure.Resultat_Analyse
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM inserted) RETURN;
    IF TRIGGER_NESTLEVEL(@@PROCID) > 1 RETURN;      -- notre propre UPDATE ci-dessous

    UPDATE r
    SET est_conforme   = mesure.fn_EstConforme(r.id_parametre, terrain.fn_UsagePoint(pt.type_point), r.valeur),
        classe_qualite = IIF(pt.type_point IN ('SORTIE_STATION','RESEAU'), NULL, mesure.fn_ClasseQualite(r.id_parametre, r.valeur))
    FROM mesure.Resultat_Analyse r
    JOIN inserted i ON i.id_prelevement = r.id_prelevement AND i.id_parametre = r.id_parametre
    JOIN mesure.Prelevement p ON p.id_prelevement = r.id_prelevement
    JOIN terrain.Point_Surveillance pt ON pt.id_point = p.id_point;

    IF CAST(SESSION_CONTEXT(N'chargement_masse') AS INT) = 1 RETURN;

    INSERT INTO pilotage.Alerte (date_alerte, categorie, niveau, origine, id_point, id_station, message)
    SELECT COALESCE(p.date_resultat, p.date_prelevement),
           IIF(v.usage = 'EAU_POTABLE', IIF(pq.famille = 'MICROBIOLOGIQUE', 'MICROBIOLOGIE', 'NON_CONFORMITE'), 'DEPASSEMENT'),
           IIF(v.usage = 'EAU_POTABLE' AND (pq.famille IN ('MICROBIOLOGIQUE','METAL') OR pq.code IN ('NO3','PEST','MCLR')), 'Critique', 'Attention'),
           'LABO', pt.id_point, pt.id_station,
           CONCAT(pq.nom, N' = ', FORMAT(r.valeur, 'G6'), N' ', pq.unite, N' au point ', pt.code,
                  N' (limite ', COALESCE(FORMAT(n.valeur_max, 'G6'), CONCAT(N'min ', FORMAT(n.valeur_min, 'G6'))), N', ', n.reference, N')')
    FROM inserted i
    JOIN mesure.Resultat_Analyse r ON r.id_prelevement = i.id_prelevement AND r.id_parametre = i.id_parametre
    JOIN mesure.Prelevement p ON p.id_prelevement = r.id_prelevement
    JOIN terrain.Point_Surveillance pt ON pt.id_point = p.id_point
    JOIN ref.Parametre_Qualite pq ON pq.id_parametre = r.id_parametre
    CROSS APPLY (SELECT terrain.fn_UsagePoint(pt.type_point) AS usage) v
    JOIN ref.Norme n ON n.id_parametre = r.id_parametre AND n.usage = v.usage
    WHERE r.est_conforme = 0;
END;
GO

/* Les résultats VALIDÉS sont la preuve sanitaire : on ne les supprime pas, sauf purge explicite. */
CREATE OR ALTER TRIGGER mesure.trg_Resultat_Protection
ON mesure.Resultat_Analyse
INSTEAD OF DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF CAST(SESSION_CONTEXT(N'purge_autorisee') AS INT) = 1
       OR NOT EXISTS (SELECT 1 FROM deleted d JOIN mesure.Prelevement p ON p.id_prelevement = d.id_prelevement WHERE p.statut = 'VALIDE')
    BEGIN
        DELETE r FROM mesure.Resultat_Analyse r JOIN deleted d ON d.id_prelevement = r.id_prelevement AND d.id_parametre = r.id_parametre;
        RETURN;
    END;
    THROW 50010, N'Suppression refusée : un résultat de laboratoire validé ne peut pas être supprimé (traçabilité sanitaire).', 1;
END;
GO

/* ---------------------------------------------------------------- Sondes */
/* Contrôle de plausibilité : valeur physiquement impossible ou figée -> donnée SUSPECTE + alerte capteur. */
CREATE OR ALTER TRIGGER mesure.trg_Sonde_Plausibilite
ON mesure.Mesure_Sonde
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM inserted) RETURN;

    DECLARE @suspects TABLE (id_point INT, date_mesure DATE, motif NVARCHAR(200));
    INSERT INTO @suspects
    SELECT i.id_point, i.date_mesure,
           CONCAT_WS(N' ; ',
             IIF(i.ph NOT BETWEEN 4 AND 11, N'pH hors plage physique', NULL),
             IIF(i.turbidite_ntu > 3000, N'turbidité hors plage', NULL),
             IIF(i.oxygene_mg_l > 20, N'oxygène sursaturé improbable', NULL),
             IIF(i.temperature_c NOT BETWEEN 0 AND 40, N'température hors plage', NULL),
             IIF(f.nb_identiques >= 4, N'conductivité figée depuis 5 jours (capteur bloqué)', NULL))
    FROM inserted i
    OUTER APPLY (SELECT COUNT(*) AS nb_identiques FROM mesure.Mesure_Sonde s
                 WHERE s.id_point = i.id_point AND s.date_mesure BETWEEN DATEADD(DAY, -4, i.date_mesure) AND DATEADD(DAY, -1, i.date_mesure)
                   AND s.conductivite_us = i.conductivite_us) f
    WHERE i.ph NOT BETWEEN 4 AND 11 OR i.turbidite_ntu > 3000 OR i.oxygene_mg_l > 20
       OR i.temperature_c NOT BETWEEN 0 AND 40 OR f.nb_identiques >= 4;

    IF NOT EXISTS (SELECT 1 FROM @suspects) RETURN;

    UPDATE s SET statut_donnee = 'SUSPECTE'
    FROM mesure.Mesure_Sonde s JOIN @suspects x ON x.id_point = s.id_point AND x.date_mesure = s.date_mesure;

    IF CAST(SESSION_CONTEXT(N'chargement_masse') AS INT) = 1 RETURN;

    INSERT INTO pilotage.Alerte (date_alerte, categorie, niveau, origine, id_point, message)
    SELECT x.date_mesure, 'DONNEE_CAPTEUR', 'Attention', 'TRIGGER', x.id_point,
           CONCAT(N'Sonde ', p.code, N' : ', x.motif, N'. Vérifier et étalonner.')
    FROM @suspects x JOIN terrain.Point_Surveillance p ON p.id_point = x.id_point;
END;
GO

/* ---------------------------------------------------------------- Production */
/* Chaque journée d'exploitation devient un LOT, déclaré conforme ou non aux normes de l'eau distribuée.
   Un lot non conforme lève une alerte critique à destination de la station. */
CREATE OR ALTER TRIGGER traitement.trg_Exploitation_Lot
ON traitement.Exploitation
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM inserted) RETURN;

    DECLARE @lots TABLE (id_station INT, date_production DATE, volume_m3 INT, motif NVARCHAR(300));
    INSERT INTO @lots
    SELECT i.id_station, i.date_exploitation, i.volume_produit_m3,
           NULLIF(CONCAT_WS(N', ',
             IIF(i.turbidite_traitee > 1, CONCAT(N'turbidité ', i.turbidite_traitee, N' NTU'), NULL),
             IIF(i.ecoli_traite > 0, CONCAT(N'E. coli ', i.ecoli_traite, N' UFC/100 mL'), NULL),
             IIF(i.nitrates_traite > 50, CONCAT(N'nitrates ', i.nitrates_traite, N' mg/L'), NULL),
             IIF(i.thm_ug_l > 100, CONCAT(N'THM ', i.thm_ug_l, N' µg/L'), NULL),
             IIF(i.aluminium_ug_l > 200, CONCAT(N'aluminium ', i.aluminium_ug_l, N' µg/L'), NULL),
             IIF(i.pesticides_traite_ug_l > 0.5, CONCAT(N'pesticides ', i.pesticides_traite_ug_l, N' µg/L'), NULL),
             IIF(i.chlore_residuel_mg_l < 0.1, N'chlore résiduel insuffisant', NULL)), N'')
    FROM inserted i;

    MERGE traitement.Lot_Production AS t
    USING @lots AS s ON t.id_station = s.id_station AND t.date_production = s.date_production
    WHEN MATCHED THEN UPDATE SET volume_m3 = s.volume_m3, conforme = IIF(s.motif IS NULL, 1, 0), motif_non_conformite = s.motif
    WHEN NOT MATCHED THEN INSERT (id_station, date_production, volume_m3, conforme, motif_non_conformite)
                          VALUES (s.id_station, s.date_production, s.volume_m3, IIF(s.motif IS NULL, 1, 0), s.motif);

    IF CAST(SESSION_CONTEXT(N'chargement_masse') AS INT) = 1 RETURN;

    INSERT INTO pilotage.Alerte (date_alerte, categorie, niveau, origine, id_station, message)
    SELECT l.date_production, 'TRAITEMENT', 'Critique', 'TRIGGER', l.id_station,
           CONCAT(N'Lot non conforme à ', st.code, N' le ', FORMAT(l.date_production, 'dd/MM/yyyy'), N' : ', l.motif)
    FROM @lots l JOIN traitement.Station st ON st.id_station = l.id_station
    WHERE l.motif IS NOT NULL;
END;
GO

/* ---------------------------------------------------------------- Alertes -> notifications */
/* Chaque alerte est routée vers les abonnés concernés (catégorie, niveau minimal, station).
   La file d'attente est consommée par pilotage.sp_EnvoyerNotifications (UPDLOCK, READPAST). */
CREATE OR ALTER TRIGGER pilotage.trg_Alerte_Notification
ON pilotage.Alerte
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO pilotage.Notification (id_alerte, id_abonnement)
    SELECT i.id_alerte, ab.id_abonnement
    FROM inserted i
    JOIN pilotage.Abonnement_Alerte ab
      ON (ab.categorie IS NULL OR ab.categorie = i.categorie)
     AND (ab.id_station IS NULL OR ab.id_station = i.id_station
          OR ab.id_station = (SELECT id_station FROM terrain.Point_Surveillance p WHERE p.id_point = i.id_point))
     AND CASE i.niveau WHEN 'Critique' THEN 3 WHEN 'Attention' THEN 2 ELSE 1 END
      >= CASE ab.niveau_min WHEN 'Critique' THEN 3 WHEN 'Attention' THEN 2 ELSE 1 END;
END;
GO

/* ---------------------------------------------------------------- Incidents : journal des décisions */
CREATE OR ALTER TRIGGER pilotage.trg_Incident_Journal
ON pilotage.Incident
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO audit.Journal_Operation (operation, objet, detail)
    SELECT 'INCIDENT_STATUT', CONCAT(N'Incident ', i.id_incident),
           (SELECT d.statut AS ancien, i.statut AS nouveau, i.id_source_presumee AS source FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
    FROM inserted i JOIN deleted d ON d.id_incident = i.id_incident
    WHERE d.statut <> i.statut;
END;
GO

/* ---------------------------------------------------------------- Normes : traçabilité des changements */
CREATE OR ALTER TRIGGER ref.trg_Norme_Journal
ON ref.Norme
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO audit.Journal_Operation (operation, objet, detail)
    SELECT CASE WHEN d.id_norme IS NULL THEN 'NORME_AJOUT' WHEN i.id_norme IS NULL THEN 'NORME_SUPPRESSION' ELSE 'NORME_MODIFICATION' END,
           CONCAT(pq.code, N' / ', COALESCE(i.usage, d.usage)),
           (SELECT d.valeur_max AS ancien_max, i.valeur_max AS nouveau_max, COALESCE(i.reference, d.reference) AS reference
            FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
    FROM inserted i
    FULL JOIN deleted d ON d.id_norme = i.id_norme
    JOIN ref.Parametre_Qualite pq ON pq.id_parametre = COALESCE(i.id_parametre, d.id_parametre);
END;
GO

/* ---------------------------------------------------------------- DDL : qui a modifié le schéma */
IF EXISTS (SELECT 1 FROM sys.triggers WHERE name = 'trg_Journal_DDL' AND parent_class = 0)
    DROP TRIGGER trg_Journal_DDL ON DATABASE;
GO
CREATE TRIGGER trg_Journal_DDL
ON DATABASE
FOR DDL_TABLE_EVENTS, DDL_VIEW_EVENTS, DDL_PROCEDURE_EVENTS, DDL_FUNCTION_EVENTS, DDL_TRIGGER_EVENTS, DDL_INDEX_EVENTS
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @e XML = EVENTDATA();
    INSERT INTO audit.Journal_DDL (utilisateur, evenement, objet, commande)
    VALUES (@e.value('(/EVENT_INSTANCE/LoginName)[1]', 'SYSNAME'),
            @e.value('(/EVENT_INSTANCE/EventType)[1]', 'NVARCHAR(100)'),
            CONCAT(@e.value('(/EVENT_INSTANCE/SchemaName)[1]', 'SYSNAME'), N'.', @e.value('(/EVENT_INSTANCE/ObjectName)[1]', 'SYSNAME')),
            LEFT(@e.value('(/EVENT_INSTANCE/TSQLCommand/CommandText)[1]', 'NVARCHAR(MAX)'), 4000));
END;
GO

PRINT N'05 — Déclencheurs créés.';
GO

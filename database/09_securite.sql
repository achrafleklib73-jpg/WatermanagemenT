/* =====================================================================================
   SIGIE — Fichier 09 : sécurité
   Notions : rôles applicatifs et moindre privilège (GRANT / DENY par schéma et par objet),
             utilisateurs sans connexion (démonstration), ROW-LEVEL SECURITY (prédicats de
             filtre et de blocage), DYNAMIC DATA MASKING (défini dans 01), trigger DDL
             d'audit des modifications de structure (EVENTDATA).
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO

/* ---------- 1. Rôles (un rôle = un métier) ---------- */
CREATE ROLE role_operateur;            -- agents de terrain : saisie des mesures, suivi des interventions
CREATE ROLE role_analyste;             -- bureau d'études : lecture seule, données personnelles masquées
CREATE ROLE role_service_ia;           -- compte technique du programme Python
CREATE ROLE role_decideur_regional;    -- direction régionale : décisions sur SA région
CREATE ROLE role_direction_nationale;  -- direction générale : toutes les régions
GO

-- Opérateur : uniquement via les procédures (jamais d'accès direct aux tables)
GRANT EXECUTE ON hydro.sp_AjouterMesurePluie             TO role_operateur;
GRANT EXECUTE ON hydro.sp_AjouterMesureBarrage           TO role_operateur;
GRANT EXECUTE ON distrib.sp_EnregistrerConsommation      TO role_operateur;
GRANT EXECUTE ON qualite.sp_EnregistrerAnalyse           TO role_operateur;
GRANT EXECUTE ON qualite.sp_SaisirResultatLabo           TO role_operateur;
GRANT EXECUTE ON pilotage.sp_ChangerStatutIntervention   TO role_operateur;
GRANT SELECT  ON pilotage.vw_AlertesActives              TO role_operateur;
GRANT SELECT  ON pilotage.vw_InterventionsOuvertes       TO role_operateur;
GRANT SELECT  ON pilotage.Alerte                         TO role_operateur;
GRANT SELECT  ON pilotage.Intervention                   TO role_operateur;

-- Analyste : lecture des schémas métier, pas des journaux d'audit ni de la sécurité
GRANT SELECT ON SCHEMA::ref      TO role_analyste;
GRANT SELECT ON SCHEMA::hydro    TO role_analyste;
GRANT SELECT ON SCHEMA::distrib  TO role_analyste;
GRANT SELECT ON SCHEMA::mer      TO role_analyste;
GRANT SELECT ON SCHEMA::qualite  TO role_analyste;
GRANT SELECT ON SCHEMA::assain   TO role_analyste;
GRANT SELECT ON SCHEMA::pilotage TO role_analyste;
GRANT SELECT ON SCHEMA::ia       TO role_analyste;
GRANT EXECUTE ON pilotage.sp_RapportMensuel TO role_analyste;
DENY  SELECT ON SCHEMA::audit    TO role_analyste;
DENY  SELECT ON SCHEMA::secu     TO role_analyste;

-- Service IA : lit les exports, écrit prévisions / scores / entraînements
GRANT EXECUTE ON SCHEMA::ia TO role_service_ia;
GRANT SELECT  ON SCHEMA::ia TO role_service_ia;

-- Référentiels (régions, calendrier, paramètres) : lisibles par tous les rôles métier
GRANT SELECT  ON SCHEMA::ref      TO role_decideur_regional, role_operateur;

-- Décideur régional : tableaux de bord + décisions
GRANT SELECT  ON SCHEMA::hydro    TO role_decideur_regional;
GRANT SELECT  ON SCHEMA::pilotage TO role_decideur_regional;
GRANT SELECT  ON SCHEMA::qualite  TO role_decideur_regional;
GRANT SELECT  ON distrib.vw_PerformanceSecteurs TO role_decideur_regional;
GRANT EXECUTE ON pilotage.sp_PlanRationnement     TO role_decideur_regional;
GRANT EXECUTE ON pilotage.sp_PlanifierDessalement TO role_decideur_regional;
GRANT EXECUTE ON pilotage.sp_AllouerEau           TO role_decideur_regional;
GRANT EXECUTE ON pilotage.sp_SimulerScenario      TO role_decideur_regional;
GRANT EXECUTE ON pilotage.sp_RapportMensuel       TO role_decideur_regional;
GRANT EXECUTE ON pilotage.sp_OuvrirIntervention   TO role_decideur_regional;

-- Direction nationale = décideur + vision nationale + traitement quotidien
ALTER ROLE role_decideur_regional ADD MEMBER role_direction_nationale;
GRANT EXECUTE ON pilotage.sp_TraitementQuotidien TO role_direction_nationale;
GRANT EXECUTE ON distrib.sp_ModifierTarif        TO role_direction_nationale;

-- Personne ne supprime l'historique, quel que soit son rôle
DENY DELETE ON SCHEMA::hydro   TO role_operateur, role_analyste, role_service_ia, role_decideur_regional;
DENY DELETE ON SCHEMA::qualite TO role_operateur, role_analyste, role_service_ia, role_decideur_regional;
GO

/* ---------- 2. Utilisateurs de démonstration (sans connexion serveur) ---------- */
CREATE USER u_operateur_casa  WITHOUT LOGIN;
CREATE USER u_decideur_souss  WITHOUT LOGIN;
CREATE USER u_analyste        WITHOUT LOGIN;
CREATE USER u_service_ia      WITHOUT LOGIN;
CREATE USER u_directeur       WITHOUT LOGIN;
ALTER ROLE role_operateur           ADD MEMBER u_operateur_casa;
ALTER ROLE role_decideur_regional   ADD MEMBER u_decideur_souss;
ALTER ROLE role_analyste            ADD MEMBER u_analyste;
ALTER ROLE role_service_ia          ADD MEMBER u_service_ia;
ALTER ROLE role_direction_nationale ADD MEMBER u_directeur;

INSERT INTO secu.Utilisateur_Region (nom_utilisateur, id_region)
SELECT v.u, r.id_region
FROM (VALUES ('u_operateur_casa', 'CAS'), ('u_decideur_souss', 'SMA'),
             ('u_analyste', 'CAS'), ('u_analyste', 'BMK'), ('u_analyste', 'SMA')) v(u, code)
JOIN ref.Region r ON r.code = v.code;
GO

/* ---------- 3. ROW-LEVEL SECURITY : chaque utilisateur ne voit que sa région ---------- */
CREATE OR ALTER FUNCTION secu.fn_PredicatRegion (@id_region INT)
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    SELECT 1 AS acces
    WHERE @id_region IS NULL                                   -- alertes nationales : visibles par tous
       OR IS_MEMBER('db_owner') = 1
       OR IS_MEMBER('role_direction_nationale') = 1
       OR IS_MEMBER('role_service_ia') = 1
       OR EXISTS (SELECT 1 FROM secu.Utilisateur_Region ur
                  WHERE ur.nom_utilisateur = USER_NAME() AND ur.id_region = @id_region);
GO

CREATE OR ALTER FUNCTION secu.fn_PredicatSecteur (@id_secteur INT)
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    SELECT 1 AS acces
    FROM distrib.Secteur_Reseau s
    JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
    CROSS APPLY secu.fn_PredicatRegion(z.id_region) p
    WHERE s.id_secteur = @id_secteur;
GO

CREATE SECURITY POLICY secu.pol_PerimetreRegional
    ADD FILTER PREDICATE secu.fn_PredicatRegion(id_region)   ON pilotage.Alerte,
    ADD FILTER PREDICATE secu.fn_PredicatRegion(id_region)   ON pilotage.Intervention,
    ADD BLOCK  PREDICATE secu.fn_PredicatRegion(id_region)   ON pilotage.Intervention AFTER INSERT,
    ADD FILTER PREDICATE secu.fn_PredicatSecteur(id_secteur) ON distrib.Abonne
WITH (STATE = ON, SCHEMABINDING = ON);
GO

/* ---------- 4. Audit des changements de structure (trigger DDL de base de données) ---------- */
CREATE OR ALTER TRIGGER trg_DDL_Audit
ON DATABASE
FOR DDL_DATABASE_LEVEL_EVENTS
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @e XML = EVENTDATA();
    INSERT INTO audit.Journal_DDL (utilisateur, evenement, objet, commande)
    VALUES (@e.value('(/EVENT_INSTANCE/LoginName)[1]', 'NVARCHAR(128)'),
            @e.value('(/EVENT_INSTANCE/EventType)[1]', 'NVARCHAR(100)'),
            CONCAT(@e.value('(/EVENT_INSTANCE/SchemaName)[1]', 'NVARCHAR(128)'), '.',
                   @e.value('(/EVENT_INSTANCE/ObjectName)[1]', 'NVARCHAR(128)')),
            @e.value('(/EVENT_INSTANCE/TSQLCommand/CommandText)[1]', 'NVARCHAR(MAX)'));
END;
GO
PRINT N'09 — Sécurité configurée (5 rôles, RLS, masquage, audit DDL).';
GO

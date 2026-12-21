/* =====================================================================================
   SIGIE — Système Intégré de Gestion Intelligente de l'Eau
   Fichier 00 : création de la base et des schémas

   Cible     : SQL Server 2017 ou plus récent (testé sur SQL Server 2025 Express)
   Exécution : deploy.ps1 (recommandé) ou SSMS, fichiers 00 -> 11 dans l'ordre.
   ATTENTION : ce fichier SUPPRIME puis recrée la base GestionEau.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE master;
GO
IF DB_ID(N'GestionEau') IS NOT NULL
BEGIN
    ALTER DATABASE GestionEau SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE GestionEau;
END;
GO
CREATE DATABASE GestionEau;
GO
-- fichiers pré-dimensionnés : évite des dizaines d'auto-croissances pendant la génération des données
ALTER DATABASE GestionEau MODIFY FILE (NAME = N'GestionEau',     SIZE = 256MB, FILEGROWTH = 64MB);
ALTER DATABASE GestionEau MODIFY FILE (NAME = N'GestionEau_log', SIZE = 128MB, FILEGROWTH = 64MB);
ALTER DATABASE GestionEau SET RECOVERY SIMPLE;
ALTER DATABASE GestionEau SET READ_COMMITTED_SNAPSHOT ON;   -- lectures du tableau de bord sans bloquer les saisies
GO
USE GestionEau;
GO
/* Un schéma par domaine métier : droits attribuables par domaine, lisibilité du modèle. */
CREATE SCHEMA ref      AUTHORIZATION dbo;   -- référentiels : régions, calendrier, paramètres
GO
CREATE SCHEMA hydro    AUTHORIZATION dbo;   -- ressources : pluie, neige, barrages, nappes
GO
CREATE SCHEMA distrib  AUTHORIZATION dbo;   -- distribution : zones, réseau, abonnés, facturation
GO
CREATE SCHEMA mer      AUTHORIZATION dbo;   -- eau de mer : dessalement
GO
CREATE SCHEMA qualite  AUTHORIZATION dbo;   -- qualité sanitaire de l'eau
GO
CREATE SCHEMA assain   AUTHORIZATION dbo;   -- assainissement : épuration et réutilisation
GO
CREATE SCHEMA pilotage AUTHORIZATION dbo;   -- décision : alertes, allocations, interventions, KPI, scénarios
GO
CREATE SCHEMA ia       AUTHORIZATION dbo;   -- intelligence artificielle : modèles, entraînements, prévisions
GO
CREATE SCHEMA audit    AUTHORIZATION dbo;   -- traçabilité : journaux, erreurs, exécutions
GO
CREATE SCHEMA secu     AUTHORIZATION dbo;   -- sécurité : prédicats Row-Level Security
GO
CREATE SCHEMA test     AUTHORIZATION dbo;   -- tests unitaires automatisés
GO
PRINT N'00 — Base GestionEau et 11 schémas créés.';
GO

/* =====================================================================================
   SIGIE-Q — Surveillance prédictive de la qualité de l'eau et pilotage de la production
   (Programme Smart Water, partie 5 : qualité, pollution, captage, traitement et production)

   Fichier 00 : création de la base et des schémas
   Cible     : SQL Server 2019 ou plus récent (testé sur SQL Server 2025 Express)
   Exécution : deploy.ps1 (recommandé) ou SSMS / VS Code, fichiers 00 -> 10 dans l'ordre.
   ATTENTION : ce fichier SUPPRIME puis recrée la base QualiteEau.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE master;
GO
IF DB_ID(N'QualiteEau') IS NOT NULL
BEGIN
    ALTER DATABASE QualiteEau SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE QualiteEau;
END;
GO
CREATE DATABASE QualiteEau;
GO
ALTER DATABASE QualiteEau MODIFY FILE (NAME = N'QualiteEau',     SIZE = 192MB, FILEGROWTH = 64MB);
ALTER DATABASE QualiteEau MODIFY FILE (NAME = N'QualiteEau_log', SIZE = 128MB, FILEGROWTH = 64MB);
ALTER DATABASE QualiteEau SET RECOVERY SIMPLE;
ALTER DATABASE QualiteEau SET READ_COMMITTED_SNAPSHOT ON;   -- le tableau de bord lit sans bloquer les saisies
GO
USE QualiteEau;
GO
/* Un schéma par domaine : droits attribuables par domaine, modèle lisible. */
CREATE SCHEMA ref       AUTHORIZATION dbo;   -- référentiels : paramètres de qualité, normes, grille, calendrier
GO
CREATE SCHEMA terrain   AUTHORIZATION dbo;   -- bassin, masses d'eau, points de surveillance, sources de pollution, graphe
GO
CREATE SCHEMA mesure    AUTHORIZATION dbo;   -- météo, sondes en continu, prélèvements et analyses de laboratoire
GO
CREATE SCHEMA traitement AUTHORIZATION dbo;  -- stations, filière, exploitation, réactifs, équipements, lots produits (5.2)
GO
CREATE SCHEMA reseau    AUTHORIZATION dbo;   -- réservoirs et secteurs desservis : traçabilité jusqu'au robinet
GO
CREATE SCHEMA pilotage  AUTHORIZATION dbo;   -- incidents, alertes, interventions, notifications, décisions
GO
CREATE SCHEMA ia        AUTHORIZATION dbo;   -- registre des modèles, prévisions, scores, recommandations
GO
CREATE SCHEMA audit     AUTHORIZATION dbo;   -- journaux, erreurs, exécutions, contrôle des données
GO
CREATE SCHEMA secu      AUTHORIZATION dbo;   -- sécurité : prédicats Row-Level Security
GO
CREATE SCHEMA test      AUTHORIZATION dbo;   -- tests unitaires automatisés
GO
PRINT N'00 — Base QualiteEau et 10 schémas créés.';
GO

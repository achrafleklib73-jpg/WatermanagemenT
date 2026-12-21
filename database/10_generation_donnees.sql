/* =====================================================================================
   SIGIE — Fichier 10 : génération de 2 ans de données (1 année normale + 1 année sèche)
   Durée indicative : 1 à 3 minutes.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO
DECLARE @hier DATE = DATEADD(DAY, -1, CAST(GETDATE() AS DATE));
DECLARE @debut_normal DATE = DATEADD(DAY, -729, @hier);
DECLARE @debut_sec DATE = DATEADD(DAY, -364, @hier);
DECLARE @t0 DATETIME2 = SYSDATETIME();

-- Vérité terrain des compteurs : 4 % des abonnés connaîtront une anomalie (date de début aléatoire).
-- Les valeurs aléatoires sont figées dans une table temporaire avant l'insertion (NEWID réévalué sinon).
SELECT id_abonne, ABS(CHECKSUM(NEWID())) % 10000 AS t, ABS(CHECKSUM(NEWID())) % 3 AS k, ABS(CHECKSUM(NEWID())) % 17 AS m
INTO #tirage FROM distrib.Abonne WHERE type_abonne IN ('Domestique', 'Commercial');
INSERT INTO distrib.Anomalie_Compteur (id_abonne, type_anomalie, debut)
SELECT id_abonne, CHOOSE(k + 1, 'COMPTEUR_BLOQUE', 'FUITE_APRES_COMPTEUR', 'FRAUDE'),
       DATEFROMPARTS(YEAR(DATEADD(MONTH, -(3 + m), @hier)), MONTH(DATEADD(MONTH, -(3 + m), @hier)), 1)   -- entre 3 et 19 mois avant
FROM #tirage WHERE t < 400;
DROP TABLE #tirage;

EXEC pilotage.sp_SimulerDonnees @date_debut = @debut_normal, @nb_jours = 365, @facteur_pluie = 1.0;
EXEC pilotage.sp_SimulerDonnees @date_debut = @debut_sec,    @nb_jours = 365, @facteur_pluie = 0.6;   -- sécheresse

-- Historique : les incidents de plus de 30 jours ont été traités sur le terrain
UPDATE pilotage.Intervention
SET statut = 'Cloturee', date_cloture = DATEADD(DAY, 3, date_ouverture), rapport_cloture = N'Clôture historique (données simulées).'
WHERE id_alerte IN (SELECT id_alerte FROM pilotage.Alerte WHERE date_concernee < DATEADD(DAY, -30, @hier));
UPDATE pilotage.Alerte SET traitee = 1 WHERE date_concernee < DATEADD(DAY, -30, @hier);

-- Historique des indicateurs (90 derniers jours) pour les courbes du tableau de bord
DECLARE @d DATE = DATEADD(DAY, -89, @hier);
WHILE @d <= @hier
BEGIN
    EXEC pilotage.sp_CalculerKPI @date = @d;
    SET @d = DATEADD(DAY, 1, @d);
END;

SELECT DATEDIFF(SECOND, @t0, SYSDATETIME()) AS duree_s,
       (SELECT COUNT(*) FROM hydro.Pluviometrie)             AS releves_pluie,
       (SELECT COUNT(*) FROM hydro.Mesure_Barrage)           AS mesures_barrages,
       (SELECT COUNT(*) FROM hydro.Mesure_Nappe)             AS mesures_nappes,
       (SELECT COUNT(*) FROM distrib.Consommation_Quotidienne) AS consommations,
       (SELECT COUNT(*) FROM distrib.Mesure_Secteur)         AS mesures_secteurs,
       (SELECT COUNT(*) FROM distrib.Evenement_Fuite)        AS fuites,
       (SELECT COUNT(*) FROM qualite.Analyse)                AS analyses,
       (SELECT COUNT(*) FROM assain.Traitement_STEP)         AS traitements_step,
       (SELECT COUNT(*) FROM distrib.Facture)                AS factures,
       (SELECT COUNT(*) FROM pilotage.Alerte)                AS alertes,
       (SELECT COUNT(*) FROM pilotage.Intervention)          AS interventions;
GO
PRINT N'10 — Données générées.';
GO

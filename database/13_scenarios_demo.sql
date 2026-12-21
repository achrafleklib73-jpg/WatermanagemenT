/* =====================================================================================
   SIGIE — Fichier 11 : scénarios de démonstration  PROBLÈME -> SOLUTION
   À exécuter dans SSMS bloc par bloc (sélectionner un scénario puis F5) pendant la soutenance.
   Chaque scénario est indépendant. Certains modifient les données (orage, fuite...) :
   redéployer la base (deploy.ps1) pour repartir d'un état propre.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO

/* ============ SCÉNARIO 1 — LA PLUIE : sécheresse ou crue ? ==============================
   Problème : pluies irrégulières, sécheresse installée, orages violents imprévisibles.
   Solution : indice de sécheresse (fonction) + trigger d'alerte crue paramétrable.       */
DECLARE @hier DATE = (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage);
SELECT r.nom AS region,
       hydro.fn_PluieCumulee(r.id_region, DATEADD(DAY, -29, @hier), @hier) AS pluie_30j_mm,
       hydro.fn_IndiceSecheresse(r.id_region, @hier) AS indice_pct_normale,
       CASE WHEN hydro.fn_IndiceSecheresse(r.id_region, @hier) IS NULL THEN N'Saison sèche'
            WHEN hydro.fn_IndiceSecheresse(r.id_region, @hier) < 50 THEN N'Sécheresse sévère'
            WHEN hydro.fn_IndiceSecheresse(r.id_region, @hier) < 80 THEN N'Sécheresse modérée'
            ELSE N'Normal' END AS diagnostic
FROM ref.Region r;

DECLARE @station INT = (SELECT id_station FROM hydro.Station_Meteo WHERE nom = N'Béni Mellal');
DECLARE @auj DATE = DATEADD(DAY, 1, @hier);
EXEC hydro.sp_AjouterMesurePluie @id_station = @station, @date = @auj, @pluie_mm = 86, @temperature_c = 11;   -- orage
SELECT TOP (3) categorie, niveau, region, message FROM pilotage.vw_AlertesActives WHERE categorie = 'CRUE' ORDER BY id_alerte DESC;
GO

/* ============ SCÉNARIO 2 — LES BARRAGES : combien de temps l'eau va-t-elle durer ? ===== */
SELECT barrage, region, capacite_mm3, volume_actuel_mm3, taux_pct, etat, jours_autonomie_sans_pluie FROM hydro.vw_EtatBarrages ORDER BY taux_pct;

-- Projection à 1 an si les apports restent ceux des 30 derniers jours (fonction table multi-instructions)
SELECT jour, date_projetee, volume_mm3, taux_pct, etat
FROM hydro.fn_ProjectionBarrage((SELECT id_barrage FROM hydro.Barrage WHERE nom = N'Youssef Ben Tachfine'), 365, 1.0)
WHERE jour % 30 = 0;
GO

/* ============ SCÉNARIO 3 — LA MONTAGNE : la réserve cachée de neige ==================== */
SELECT m.nom AS montagne, CONVERT(CHAR(7), e.date_mesure, 126) AS mois, MAX(e.epaisseur_cm) AS neige_max_cm,
       CAST(SUM(f.fonte_mm3) AS DECIMAL(10,2)) AS eau_de_fonte_mm3
FROM hydro.Montagne m
JOIN hydro.Enneigement e ON e.id_montagne = m.id_montagne
CROSS APPLY (SELECT hydro.fn_ApportFonteNeige(m.id_montagne, e.date_mesure) AS fonte_mm3) f
GROUP BY m.nom, CONVERT(CHAR(7), e.date_mesure, 126)
HAVING MAX(e.epaisseur_cm) > 0
ORDER BY m.nom, mois;
GO

/* ============ SCÉNARIO 4 — LES NAPPES : la réserve de secours s'épuise =================
   Solution : tendance par RÉGRESSION LINÉAIRE en T-SQL, années restantes avant le seuil.  */
SELECT nappe, region, profondeur_actuelle_m, profondeur_critique_m, marge_m, tendance_m_par_an, annees_avant_seuil, etat
FROM hydro.vw_EtatNappes;
GO

/* ============ SCÉNARIO 5 — CONSOMMATION : fuite massive détectée par trigger =========== */
DECLARE @j DATE = DATEADD(DAY, 1, (SELECT MAX(date_conso) FROM distrib.Consommation_Quotidienne));
DECLARE @zone INT = (SELECT id_zone FROM distrib.Zone_Consommation WHERE nom = N'Casablanca');
EXEC distrib.sp_EnregistrerConsommation @id_zone = @zone, @date = @j, @volume_m3 = 980000;
SELECT TOP (3) categorie, niveau, zone, message FROM pilotage.vw_AlertesActives WHERE categorie = 'SURCONSOMMATION' ORDER BY id_alerte DESC;

BEGIN TRY   -- double saisie refusée (THROW métier)
    EXEC distrib.sp_EnregistrerConsommation @id_zone = @zone, @date = @j, @volume_m3 = 500000;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS code_erreur, ERROR_MESSAGE() AS message;
END CATCH;
GO

/* ============ SCÉNARIO 6 — RÉSEAU : où perd-on l'eau ? (eau non facturée) ============== */
SELECT code, secteur, rendement_pct, eau_non_facturee_m3, perte_valorisee_dh, pertes_m3_km_jour,
       debit_nuit_moy_m3h, mnf_ref_m3h, ecart_debit_nuit_pct, fuites_en_cours
FROM distrib.vw_PerformanceSecteurs
ORDER BY rendement_pct;
GO

/* ============ SCÉNARIO 7 — PANNE : qui est privé d'eau ? (CTE RÉCURSIVE) =============== */
EXEC distrib.sp_AnalyseImpactPanne @code_ouvrage = 'ST-CASA';
GO

/* ============ SCÉNARIO 8 — QUALITÉ : contamination après un orage ======================
   Le prélèvement est saisi ; le laboratoire répond 48 h plus tard -> le trigger réévalue,
   alerte et ouvre automatiquement une intervention prioritaire.                          */
DECLARE @p INT = (SELECT id_point FROM qualite.Point_Controle WHERE code = 'Q-BMK-R1');
DECLARE @d DATE = DATEADD(DAY, 1, (SELECT MAX(date_prelevement) FROM qualite.Analyse));
EXEC qualite.sp_EnregistrerAnalyse @id_point = @p, @date = @d, @ph = 7.3, @turbidite_ntu = 6.8, @chlore_mgl = 0.08,
     @nitrates_mgl = 35, @conductivite_uscm = 950, @temperature_c = 19, @coliformes_ufc = NULL;
SELECT date_prelevement, statut, non_conformites FROM qualite.Analyse WHERE id_point = @p AND date_prelevement = @d;

EXEC qualite.sp_SaisirResultatLabo @id_point = @p, @date = @d, @coliformes_ufc = 14;      -- 48 h plus tard
SELECT date_prelevement, statut, non_conformites FROM qualite.Analyse WHERE id_point = @p AND date_prelevement = @d;
SELECT TOP (2) id_intervention, type_intervention, priorite, statut, point_controle, description
FROM pilotage.vw_InterventionsOuvertes WHERE type_intervention = 'QUALITE' ORDER BY id_intervention DESC;
GO

/* ============ SCÉNARIO 9 — BILAN DE LA JOURNÉE : d'où vient l'eau ? ==================== */
DECLARE @hier DATE = (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage);
SELECT * FROM pilotage.fn_BilanQuotidien(@hier);
GO

/* ============ SCÉNARIO 10 — CRISE : détection (curseurs) puis rationnement ============= */
DECLARE @hier DATE = (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage);
DECLARE @souss INT = (SELECT id_region FROM ref.Region WHERE code = 'SMA');
EXEC pilotage.sp_GenererAlertes @date = @hier;
EXEC pilotage.sp_PlanRationnement @id_region = @souss, @date = @hier;
-- table TEMPORELLE : l'historique des quotas est conservé automatiquement
SELECT nom, coef_restriction, valide_depuis, valide_jusqua
FROM distrib.Zone_Consommation FOR SYSTEM_TIME ALL
WHERE id_region = @souss
ORDER BY nom, valide_depuis;
GO

/* ============ SCÉNARIO 11 — L'EAU DE MER : combien dessaler demain ? =================== */
DECLARE @demain DATE = DATEADD(DAY, 1, (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage));
DECLARE @souss INT = (SELECT id_region FROM ref.Region WHERE code = 'SMA');
DECLARE @volume DECIMAL(14,2), @cout DECIMAL(16,2);
EXEC pilotage.sp_PlanifierDessalement @id_region = @souss, @date_cible = @demain,
     @volume_recommande_m3 = @volume OUTPUT, @cout_estime_dh = @cout OUTPUT;
SELECT @volume AS volume_a_dessaler_m3, @cout AS cout_dh;
GO

/* ============ SCÉNARIO 12 — TRANSACTION : priorité absolue à l'eau potable ============= */
DECLARE @auj DATE = CAST(GETDATE() AS DATE);
DECLARE @ybt INT = (SELECT id_barrage FROM hydro.Barrage WHERE nom = N'Youssef Ben Tachfine');
DECLARE @indus INT = (SELECT id_zone FROM distrib.Zone_Consommation WHERE nom = N'Zone industrielle Aït Melloul');
DECLARE @ville INT = (SELECT id_zone FROM distrib.Zone_Consommation WHERE nom = N'Grand Agadir');
BEGIN TRY
    EXEC pilotage.sp_AllouerEau @id_barrage = @ybt, @id_zone = @indus, @volume_m3 = 20000000, @date = @auj;   -- refusée
END TRY
BEGIN CATCH
    SELECT N'Refusée' AS resultat, ERROR_NUMBER() AS code, ERROR_MESSAGE() AS message;
END CATCH;
BEGIN TRY
    EXEC pilotage.sp_AllouerEau @id_barrage = @ybt, @id_zone = @ville, @volume_m3 = 20000, @date = @auj;      -- acceptée
END TRY
BEGIN CATCH
    SELECT N'Refusée' AS resultat, ERROR_NUMBER() AS code, ERROR_MESSAGE() AS message;
END CATCH;
SELECT TOP (3) date_op, utilisateur, operation, details FROM audit.Journal_Operation ORDER BY id_journal DESC;
GO

/* ============ SCÉNARIO 13 — ET SI ? 6 mois de sécheresse extrême + 2 °C =================
   La simulation tourne dans une transaction ANNULÉE : la base n'est pas modifiée.        */
EXEC pilotage.sp_SimulerScenario @nom = N'Sécheresse extrême +2 °C', @nb_jours = 180, @facteur_pluie = 0.3, @delta_temp = 2;
EXEC pilotage.sp_SimulerScenario @nom = N'Sécheresse extrême +2 °C avec économies de 20 %', @nb_jours = 180,
     @facteur_pluie = 0.3, @delta_temp = 2, @reduction_conso_pct = 20;
SELECT s.nom, b.nom AS barrage, r.taux_final_pct, r.jours_sous_critique, r.date_seuil_critique
FROM pilotage.Scenario s JOIN pilotage.Scenario_Resultat r ON r.id_scenario = s.id_scenario
JOIN hydro.Barrage b ON b.id_barrage = r.id_barrage
ORDER BY b.nom, s.id_scenario;
GO

/* ============ SCÉNARIO 14 — FACTURATION progressive + historique des prix ============== */
SELECT conso_m3, distrib.fn_MontantFacture(conso_m3, 'Domestique') AS facture_ttc_dh,
       CAST(distrib.fn_MontantFacture(conso_m3, 'Domestique') / conso_m3 AS DECIMAL(6,2)) AS prix_moyen_m3
FROM (VALUES (5.0), (10.0), (15.0), (25.0), (40.0)) v(conso_m3);

DECLARE @t4 INT = (SELECT id_tranche FROM distrib.Tranche_Tarifaire WHERE type_abonne = 'Domestique' AND borne_sup_m3 IS NULL);
EXEC distrib.sp_ModifierTarif @id_tranche = @t4, @nouveau_prix = 16.50, @motif = N'Tarif dissuasif en période de sécheresse';
SELECT libelle, prix_m3_dh, valide_depuis, valide_jusqua
FROM distrib.Tranche_Tarifaire FOR SYSTEM_TIME ALL WHERE id_tranche = @t4 ORDER BY valide_depuis;
GO

/* ============ SCÉNARIO 15 — SÉCURITÉ : masquage des données personnelles ============== */
SELECT TOP (3) numero_contrat, nom_complet, cin, telephone, email FROM distrib.Abonne;   -- dbo : en clair
EXECUTE AS USER = 'u_analyste';
SELECT TOP (3) numero_contrat, nom_complet, cin, telephone, email FROM distrib.Abonne;   -- analyste : masqué
REVERT;
GO

/* ============ SCÉNARIO 16 — SÉCURITÉ : chaque région ne voit que ses données (RLS) ===== */
SELECT N'dbo' AS utilisateur, r.code, COUNT(*) AS alertes_visibles
FROM pilotage.Alerte a JOIN ref.Region r ON r.id_region = a.id_region GROUP BY r.code;
EXECUTE AS USER = 'u_decideur_souss';
SELECT USER_NAME() AS utilisateur, r.code, COUNT(*) AS alertes_visibles
FROM pilotage.Alerte a JOIN ref.Region r ON r.id_region = a.id_region GROUP BY r.code;
REVERT;
EXECUTE AS USER = 'u_operateur_casa';
BEGIN TRY
    DELETE FROM hydro.Pluviometrie WHERE id_mesure = 1;                    -- DENY DELETE
END TRY
BEGIN CATCH
    SELECT USER_NAME() AS utilisateur, ERROR_MESSAGE() AS refus;
END CATCH;
REVERT;
GO

/* ============ SCÉNARIO 17 — QUALITÉ DES DONNÉES : trous et valeurs aberrantes ========== */
DECLARE @fin DATE = (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage);
EXEC audit.sp_ControleQualiteDonnees @date_fin = @fin, @nb_jours = 365;
GO

/* ============ SCÉNARIO 18 — TRAITEMENT QUOTIDIEN AUTOMATISÉ (orchestrateur) =========== */
EXEC pilotage.sp_TraitementQuotidien;
SELECT TOP (12) code_kpi, perimetre, valeur, unite FROM pilotage.KPI_Journalier
WHERE date_kpi = (SELECT MAX(date_kpi) FROM pilotage.KPI_Journalier) ORDER BY code_kpi, perimetre;
GO

/* ============ SCÉNARIO 19 — RAPPORT MENSUEL ET API JSON =============================== */
DECLARE @m DATE = DATEADD(MONTH, -1, CAST(GETDATE() AS DATE));
DECLARE @annee INT = YEAR(@m), @mois INT = MONTH(@m);
EXEC pilotage.sp_RapportMensuel @annee = @annee, @mois = @mois;
EXEC pilotage.sp_TableauBord_JSON;
GO

/* ============ SCÉNARIO 20 — INTELLIGENCE ARTIFICIELLE : registre et boucle fermée ======
   (après `python -m ia.main`) : performances des modèles, prévisions vs réel, fuites et
   risques sanitaires détectés par l'IA transformés en alertes et interventions.           */
SELECT code, tache, metrique_principale, valeur_modele, reference, valeur_reference, verdict FROM ia.vw_PerformanceModeles;
-- Validation opérationnelle : 120 jours rejoués jour par jour, chaque fuite réelle face à la 1re alerte de l'IA
EXEC ia.sp_RejouerDetection @nb_jours = 120;
SELECT TOP (10) * FROM ia.vw_PrevisionsVsReel ORDER BY date_cible DESC;
SELECT id_intervention, type_intervention, priorite, secteur, point_controle, volume_perdu_estime_m3, description
FROM pilotage.vw_InterventionsOuvertes ORDER BY priorite, id_intervention;
GO

/* ============ SCÉNARIO 21 — SÉCHERESSE : l'indice SPI recommandé par l'OMM ===========
   Problème : « il pleut moins » ne suffit pas ; il faut une mesure standardisée et comparable.
   Solution : SPI à 1 et 3 mois, catégories de l'OMM (McKee).                              */
SELECT code, region, date_calcul, spi_1_mois, spi_3_mois, classe_spi_3_mois
FROM hydro.vw_IndiceSPI ORDER BY code, date_calcul;
GO

/* ============ SCÉNARIO 22 — PERTES : bilan d'eau IWA et indice ILI ===================
   Problème : un rendement de 75 % ne dit pas si le réseau est mal entretenu ou juste grand.
   Solution : ILI = pertes réelles / pertes inévitables (formule IWA), comparable entre réseaux. */
SELECT code, secteur, volume_entree_m3, conso_autorisee_facturee_m3, pertes_apparentes_m3, pertes_reelles_m3,
       pertes_reelles_l_branchement_jour, ili, classe_ili
FROM distrib.vw_BilanEauIWA ORDER BY ili DESC;
GO

/* ============ SCÉNARIO 23 — BARRAGES : courbes de gestion et transferts inter-bassins ===
   Problème : un barrage passe sous son niveau de sécurité pendant qu'un autre est excédentaire.
   Solution : optimisation des transferts (inspirée de l'autoroute de l'eau Sebou -> Bouregreg),
   dans la capacité des liaisons et sans faire passer le donneur sous sa propre courbe.     */
SELECT barrage, taux_pct, taux_cible_pct, ecart_points, ecart_mm3, statut FROM hydro.vw_PositionCourbeGestion;
EXEC pilotage.sp_OptimiserTransferts @executer = 0;          -- proposition (mettre 1 pour exécuter)
GO

/* ============ SCÉNARIO 24 — EAU DE MER : plan de la semaine avec une prévision probabiliste ===
   Problème : produire juste ce qu'il faut ; une rupture d'eau potable coûte plus cher qu'un surplus.
   Solution : Transformer -> quantiles 10/50/90 ; plan médian (Q50) ou prudent (Q90).       */
DECLARE @r INT = (SELECT id_region FROM ref.Region WHERE code = 'CAS');
EXEC pilotage.sp_PlanHebdomadaireDessalement @id_region = @r, @quantile = 'Q50';
EXEC pilotage.sp_PlanHebdomadaireDessalement @id_region = @r, @quantile = 'Q90';
GO

/* ============ SCÉNARIO 25 — COMPTEURS : pertes apparentes et fraude =====================
   Problème : compteurs bloqués, fraudes et fuites chez l'abonné passent inaperçus des mois.
   Solution : autoencodeur sur 24 mois de factures, contrôles priorisés par enjeu financier. */
SELECT TOP (15) rang_priorite, numero_contrat, type_abonne, secteur, anomalie_probable, perte_estimee_dh, intensite
FROM ia.vw_SuspectsCompteurs ORDER BY rang_priorite;
SELECT id_intervention, priorite, description FROM pilotage.vw_InterventionsOuvertes WHERE type_intervention = 'COMPTEUR' ORDER BY priorite;
GO

/* ============ SCÉNARIO 26 — MLOps : un modèle se dégrade-t-il en production ? ===========
   Problème : un modèle exact au test peut se dégrader (changement de comportement, capteurs...).
   Solution : chaque jour, prévisions confrontées au réel ; alerte au-delà de x1,5 l'erreur de test. */
DECLARE @d DATE = (SELECT MAX(date_conso) FROM distrib.Consommation_Quotidienne);
EXEC ia.sp_SurveillerDerive @date = @d;
SELECT code, JSON_QUERY(metriques, '$.importance_variables') AS importance_variables
FROM ia.vw_PerformanceModeles WHERE JSON_QUERY(metriques, '$.importance_variables') IS NOT NULL;
GO

/* ============ SCÉNARIO 27 — AGRICULTURE : combien d'eau les cultures demandent-elles vraiment ? ===
   Problème : l'irrigation consomme l'essentiel de l'eau, souvent sans référence objective.
   Solution : besoins FAO-56 (ET0 de Hargreaves x Kc - pluie efficace) / efficience, comparés au
   volume distribué ; potentiel d'économie du goutte-à-goutte (cf. programme national PNEEI).   */
SELECT hydro.fn_RayonnementExtraterrestre(-20, '20260903') AS ra_exemple_8_fao;      -- 32,2 attendu
DECLARE @f DATE = (SELECT MAX(date_conso) FROM distrib.Consommation_Quotidienne);
SELECT * FROM distrib.fn_BesoinsIrrigation(DATEADD(DAY, -364, @f), @f);
GO

/* ============ SCÉNARIO 28 — COÛT : quel est le mix d'approvisionnement le moins cher… et durable ? ===
   Solution : ordre de mérite par somme cumulée (fonction de fenêtre), eau potable prioritaire,
   eaux usées traitées réservées à l'irrigation, prélèvements limités à ce qui est soutenable.   */
DECLARE @r INT = (SELECT id_region FROM ref.Region WHERE code = 'SMA');
EXEC pilotage.sp_OptimiserMix @id_region = @r;
GO

/* ============ SCÉNARIO 29 — CRUES : vider un peu le barrage AVANT l'arrivée de l'eau =========== */
BEGIN TRANSACTION;                                                    -- démonstration sans modifier la base
    UPDATE hydro.Barrage SET volume_actuel_mm3 = capacite_mm3 * 0.99 WHERE nom = N'Bin El Ouidane';
    EXEC pilotage.sp_RecommanderLachersPreventifs;
ROLLBACK TRANSACTION;
GO

/* ============ SCÉNARIO 30 — ENVASEMENT : la capacité des barrages diminue chaque année ========= */
SELECT * FROM hydro.vw_Envasement ORDER BY annees_avant_moitie_capacite;
GO

/* ============ SCÉNARIO 31 — RISQUE : quelle est la PROBABILITÉ de passer sous le seuil critique ? ===
   Solution : Monte-Carlo, N simulations de la météo future, chacune annulée (ROLLBACK).       */
EXEC pilotage.sp_MonteCarloSecheresse @nom = N'Six mois secs (60 % de pluie, +1 °C)', @nb_tirages = 8, @nb_jours = 180,
     @facteur_pluie = 0.6, @delta_temp = 1;
GO

/* ============ SCÉNARIO 32 — TERRAIN ET CLIMAT : tournées des équipes et empreinte carbone ======= */
DECLARE @demain DATE = DATEADD(DAY, 1, CAST(GETDATE() AS DATE));
EXEC pilotage.sp_PlanifierTournees @date = @demain;
SELECT filiere, ouvrage, energie_kwh, part_renouvelable_pct, co2_tonnes, kg_co2_par_m3 FROM pilotage.vw_EnergieCarbone ORDER BY co2_tonnes DESC;
GO

/* ============ SCÉNARIO 33 — GRAPHE : d'où vient l'eau de chaque secteur ? ==================
   Solution : tables de graphe SQL Server (AS NODE / AS EDGE), MATCH et SHORTEST_PATH.
   Même résultat que la CTE récursive du scénario 7, en langage de graphe.                    */
EXEC distrib.sp_CheminsDepuis @code = 'B-MASSIRA';
EXEC distrib.sp_ProvenanceSecteurs @secteur = 'CAS-ANFA';
GO

/* ============ SCÉNARIO 34 — ALERTER LES BONNES PERSONNES ===================================
   Problème : une alerte que personne ne reçoit ne sert à rien ; trop d'alertes non plus.
   Solution : abonnements (région, catégorie, niveau), file d'attente remplie par trigger,
   envoi par lots avec UPDLOCK + READPAST (plusieurs envoyeurs sans conflit).                */
SELECT destinataire, canal, id_region, categorie, niveau_min FROM pilotage.Abonnement_Alerte;
BEGIN TRANSACTION;
    DECLARE @r INT = (SELECT id_region FROM ref.Region WHERE code = 'SMA');
    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, message)
    VALUES (CAST(GETDATE() AS DATE), 'NIVEAU_CRITIQUE', 'Critique', @r, N'Démonstration : barrage sous 15 %');
    EXEC pilotage.sp_EnvoyerNotifications @taille_lot = 50;
ROLLBACK TRANSACTION;
GO

/* ============ SCÉNARIO 35 — EXPLOITER LA BASE COMME EN PRODUCTION (DBA) ====================
   Query Store, index inutiles ou manquants, requêtes coûteuses, intégrité, sauvegarde vérifiée. */
EXEC audit.sp_RapportPerformance;
EXEC audit.sp_VerifierIntegrite;
EXEC audit.sp_Sauvegarder;              -- dossier de sauvegarde par défaut de l'instance
GO

/* ============ SCÉNARIO 36 — LA BASE SE DIAGNOSTIQUE ELLE-MÊME, PUIS ON L'OPTIMISE ==========
   1) Le Query Store montre que la facturation appelle ~65 000 fois une fonction SCALAIRE
      (et ~140 000 fois ref.fn_Param) : traitement ligne par ligne.
   2) Solution : même calcul en fonction TABLE INLINE (distrib.fn_MontantFactureTable),
      intégrée au plan de la requête -> traitement ensembliste. Un test vérifie que les
      montants sont identiques (t_Facture_VersionInlineIdentiqueAuScalaire).
   3) Mesure : ci-dessous, 2 700 factures calculées 5 fois avec chaque version.            */
SET NOCOUNT ON;
SELECT a.id_abonne, a.type_abonne, CAST(5 + a.id_abonne % 40 AS DECIMAL(8,2)) AS conso INTO #a FROM distrib.Abonne a;
DECLARE @i INT = 0, @t DATETIME2, @scal INT = 0, @inl INT = 0, @x DECIMAL(18,2);
WHILE @i < 5
BEGIN
    SET @t = SYSDATETIME(); SELECT @x = SUM(distrib.fn_MontantFacture(conso, type_abonne)) FROM #a; SET @scal += DATEDIFF(MS, @t, SYSDATETIME());
    SET @t = SYSDATETIME(); SELECT @x = SUM(m.montant_dh) FROM #a CROSS APPLY distrib.fn_MontantFactureTable(conso, type_abonne) m; SET @inl += DATEDIFF(MS, @t, SYSDATETIME());
    SET @i += 1;
END;
SELECT @scal / 5 AS fonction_scalaire_ms, @inl / 5 AS fonction_table_inline_ms, CAST(1.0 * @scal / NULLIF(@inl, 0) AS DECIMAL(6,1)) AS acceleration;
DROP TABLE #a;
GO

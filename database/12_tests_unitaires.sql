/* =====================================================================================
   SIGIE — Fichier 12 : tests unitaires automatisés
   Mini-framework inspiré de tSQLt :
     - chaque test est une procédure test.t_<nom> ;
     - le lanceur la découvre dans le catalogue (sys.procedures), l'exécute DANS une
       transaction puis l'annule (ROLLBACK) : les tests ne modifient jamais la base ;
     - les résultats sont historisés dans test.Resultat.
   Lancement : EXEC test.sp_ExecuterTous;
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO

/* =====================================================================================
   1. FRAMEWORK
   ===================================================================================== */
IF OBJECT_ID(N'test.Resultat') IS NULL
CREATE TABLE test.Resultat (
    id_resultat     BIGINT IDENTITY(1,1) CONSTRAINT PK_Test_Resultat PRIMARY KEY,
    id_lot          UNIQUEIDENTIFIER NOT NULL,
    test            SYSNAME NOT NULL,
    statut          VARCHAR(6) NOT NULL CONSTRAINT CK_Test_Statut CHECK (statut IN ('SUCCES','ECHEC')),
    message         NVARCHAR(2000) NULL,
    duree_ms        INT NOT NULL,
    date_execution  DATETIME2(0) NOT NULL CONSTRAINT DF_Test_Date DEFAULT SYSDATETIME()
);
GO

CREATE OR ALTER PROCEDURE test.sp_AssertEgal
    @attendu SQL_VARIANT, @obtenu SQL_VARIANT, @message NVARCHAR(400)
AS
BEGIN
    IF (@attendu IS NULL AND @obtenu IS NULL) OR @attendu = @obtenu RETURN;
    DECLARE @m NVARCHAR(2000) = CONCAT(@message, N' — attendu : ', ISNULL(CAST(@attendu AS NVARCHAR(200)), N'NULL'),
                                       N', obtenu : ', ISNULL(CAST(@obtenu AS NVARCHAR(200)), N'NULL'));
    THROW 50900, @m, 1;
END;
GO

CREATE OR ALTER PROCEDURE test.sp_AssertVrai
    @condition BIT, @message NVARCHAR(400)
AS
BEGIN
    IF @condition = 1 RETURN;
    THROW 50901, @message, 1;
END;
GO

CREATE OR ALTER PROCEDURE test.sp_ExecuterTous
    @filtre NVARCHAR(128) = N'%'
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @lot UNIQUEIDENTIFIER = NEWID(), @nom SYSNAME, @sql NVARCHAR(300), @t0 DATETIME2(3),
            @statut VARCHAR(6), @msg NVARCHAR(2000);

    DECLARE cur_tests CURSOR LOCAL FAST_FORWARD FOR
        SELECT p.name FROM sys.procedures p
        WHERE p.schema_id = SCHEMA_ID('test') AND p.name LIKE 't[_]%' AND p.name LIKE @filtre
        ORDER BY p.name;
    OPEN cur_tests;
    FETCH NEXT FROM cur_tests INTO @nom;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SELECT @sql = N'EXEC test.' + QUOTENAME(@nom), @t0 = SYSDATETIME(), @statut = 'SUCCES', @msg = NULL;
        BEGIN TRY
            BEGIN TRANSACTION;
            EXEC (@sql);
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;                   -- isolation : on annule tout
        END TRY
        BEGIN CATCH
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
            SELECT @statut = 'ECHEC', @msg = CONCAT(N'[', ERROR_NUMBER(), N'] ', ERROR_MESSAGE());
        END CATCH;
        INSERT INTO test.Resultat (id_lot, test, statut, message, duree_ms)
        VALUES (@lot, @nom, @statut, @msg, DATEDIFF(MILLISECOND, @t0, SYSDATETIME()));
        FETCH NEXT FROM cur_tests INTO @nom;
    END;
    CLOSE cur_tests;
    DEALLOCATE cur_tests;

    SELECT test, statut, duree_ms, message FROM test.Resultat WHERE id_lot = @lot ORDER BY statut, test;
    SELECT COUNT(*) AS tests, SUM(CASE WHEN statut = 'SUCCES' THEN 1 ELSE 0 END) AS reussis,
           SUM(CASE WHEN statut = 'ECHEC' THEN 1 ELSE 0 END) AS echoues
    FROM test.Resultat WHERE id_lot = @lot;
END;
GO

/* =====================================================================================
   2. TESTS — fonctions
   ===================================================================================== */
CREATE OR ALTER PROCEDURE test.t_Facture_TarificationProgressive
AS
BEGIN
    -- 15 m³ : 6 x 2,80 + 6 x 7,50 + 3 x 9,80 = 91,20 HT ; + 7 DH de redevance ; x 1,07 (TVA) = 105,07
    DECLARE @f15 DECIMAL(10,2) = distrib.fn_MontantFacture(15, 'Domestique');
    EXEC test.sp_AssertEgal 105.07, @f15, N'Facture 15 m³';
    DECLARE @zero DECIMAL(10,2) = distrib.fn_MontantFacture(0, 'Domestique');
    EXEC test.sp_AssertEgal 7.49, @zero, N'Facture 0 m³ = redevance seule';
    DECLARE @m30 DECIMAL(10,2) = distrib.fn_MontantFacture(30, 'Domestique'),
            @m15 DECIMAL(10,2) = distrib.fn_MontantFacture(15, 'Domestique');
    DECLARE @ok BIT = CASE WHEN @m30 / 30 > @m15 / 15 THEN 1 ELSE 0 END;
    EXEC test.sp_AssertVrai @ok, N'Le prix moyen du m³ doit augmenter avec la consommation';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Facture_VersionInlineIdentiqueAuScalaire
AS
BEGIN
    -- l'optimisation (fonction table inline) doit donner exactement le même montant que la fonction scalaire
    DECLARE @ecarts INT = (SELECT COUNT(*)
                           FROM (VALUES (0.0, 'Domestique'), (5.5, 'Domestique'), (15.0, 'Domestique'), (42.0, 'Domestique'),
                                        (30.0, 'Commercial'), (80.0, 'Commercial'), (120.0, 'Administration')) v(conso, typ)
                           CROSS APPLY distrib.fn_MontantFactureTable(v.conso, v.typ) m
                           WHERE m.montant_dh <> distrib.fn_MontantFacture(v.conso, v.typ));
    EXEC test.sp_AssertEgal 0, @ecarts, N'Montants identiques entre la version inline et la version scalaire';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Qualite_FonctionNonConformites
AS
BEGIN
    DECLARE @nc NVARCHAR(200) = qualite.fn_NonConformites(7.2, 0.5, 0.5, 62, 900, 0);
    DECLARE @ok BIT = CASE WHEN @nc LIKE N'%Nitrates%' THEN 1 ELSE 0 END;
    EXEC test.sp_AssertVrai @ok, N'62 mg/L de nitrates doit être non conforme';
    SET @nc = qualite.fn_NonConformites(7.2, 0.5, 0.5, 20, 900, 0);
    EXEC test.sp_AssertEgal NULL, @nc, N'Une eau dans les normes ne doit avoir aucune non-conformité';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Nappe_RegressionLineaire
AS
BEGIN
    -- nappe fictive dont le niveau baisse exactement de 1 m par an : la pente estimée doit valoir 1,000
    INSERT INTO hydro.Nappe (nom, id_region, superficie_km2, porosite_efficace, coef_infiltration, profondeur_actuelle_m, profondeur_critique_m)
    VALUES (N'Nappe de test', 1, 100, 0.05, 0.01, 10, 99);
    DECLARE @id INT = SCOPE_IDENTITY(), @fin DATE = '20261231';
    INSERT INTO hydro.Mesure_Nappe (id_nappe, date_mesure, profondeur_m, prelevement_m3, recharge_m3)
    SELECT @id, DATEADD(DAY, -n, @fin), 10 + (365 - n) / 365.0, 0, 0
    FROM (SELECT TOP (365) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS n FROM sys.all_objects) t;
    DECLARE @pente DECIMAL(8,3) = hydro.fn_TendanceNappe(@id, @fin, 365);
    EXEC test.sp_AssertEgal 1.000, @pente, N'Pente de la régression (m/an)';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Graphe_ImpactPanneStationCasablanca
AS
BEGIN
    DECLARE @id INT = (SELECT id_ouvrage FROM distrib.Ouvrage WHERE code = 'ST-CASA');
    DECLARE @secteurs INT, @habitants INT;
    SELECT @secteurs = SUM(CASE WHEN type_ouvrage = 'SECTEUR' THEN 1 ELSE 0 END), @habitants = SUM(ISNULL(population_desservie, 0))
    FROM distrib.fn_OuvragesImpactes(@id);
    EXEC test.sp_AssertEgal 4, @secteurs, N'Secteurs en aval de la station de Casablanca';
    EXEC test.sp_AssertEgal 4300000, @habitants, N'Habitants touchés';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Projection_NombreDeJours
AS
BEGIN
    DECLARE @n INT = (SELECT COUNT(*) FROM hydro.fn_ProjectionBarrage(1, 60, 1.0));
    EXEC test.sp_AssertEgal 60, @n, N'La projection doit produire une ligne par jour';
END;
GO

/* =====================================================================================
   3. TESTS — procédures et transactions
   ===================================================================================== */
CREATE OR ALTER PROCEDURE test.t_Barrage_BilanHydrique
AS
BEGIN
    DECLARE @v0 DECIMAL(14,4) = (SELECT volume_actuel_mm3 FROM hydro.Barrage WHERE id_barrage = 1);
    DECLARE @d DATE = DATEADD(DAY, 1, (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage WHERE id_barrage = 1));
    EXEC hydro.sp_AjouterMesureBarrage @id_barrage = 1, @date = @d, @apport_mm3 = 2, @lacher_mm3 = 1, @evaporation_mm3 = 0.5;
    DECLARE @delta DECIMAL(14,4) = (SELECT volume_actuel_mm3 FROM hydro.Barrage WHERE id_barrage = 1) - @v0;
    EXEC test.sp_AssertEgal 0.5000, @delta, N'volume = volume + apport - lâcher - évaporation';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Barrage_DateAnterieureRefusee
AS
BEGIN
    DECLARE @err INT = 0, @d DATE = (SELECT MIN(date_mesure) FROM hydro.Mesure_Barrage WHERE id_barrage = 1);
    BEGIN TRY
        EXEC hydro.sp_AjouterMesureBarrage @id_barrage = 1, @date = @d, @apport_mm3 = 1, @lacher_mm3 = 1;
    END TRY
    BEGIN CATCH
        SET @err = ERROR_NUMBER();
    END CATCH;
    EXEC test.sp_AssertEgal 50032, @err, N'Une mesure antérieure doit être refusée';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Barrage_DeversementEtAlerte
AS
BEGIN
    UPDATE hydro.Barrage SET volume_actuel_mm3 = capacite_mm3 - 1 WHERE id_barrage = 3;
    DECLARE @d DATE = DATEADD(DAY, 1, (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage WHERE id_barrage = 3));
    UPDATE pilotage.Alerte SET traitee = 1 WHERE categorie = 'DEVERSEMENT';
    EXEC hydro.sp_AjouterMesureBarrage @id_barrage = 3, @date = @d, @apport_mm3 = 5, @lacher_mm3 = 0;
    DECLARE @dev DECIMAL(12,4) = (SELECT deversement_mm3 FROM hydro.Mesure_Barrage WHERE id_barrage = 3 AND date_mesure = @d);
    EXEC test.sp_AssertEgal 4.0000, @dev, N'Excédent évacué par le déversoir';
    DECLARE @a INT = (SELECT COUNT(*) FROM pilotage.Alerte WHERE id_barrage = 3 AND categorie = 'DEVERSEMENT' AND traitee = 0);
    EXEC test.sp_AssertEgal 1, @a, N'Alerte déversement créée par le trigger';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Allocation_RefuseeSousLePlancher
AS
BEGIN
    DECLARE @err INT = 0, @v0 DECIMAL(14,4) = (SELECT volume_actuel_mm3 FROM hydro.Barrage WHERE id_barrage = 3);
    DECLARE @zone INT = (SELECT id_zone FROM distrib.Zone_Consommation WHERE type_zone = 'Industrielle');
    BEGIN TRY
        EXEC pilotage.sp_AllouerEau @id_barrage = 3, @id_zone = @zone, @volume_m3 = 50000000, @date = '20261122', @afficher = 0;
    END TRY
    BEGIN CATCH
        SET @err = ERROR_NUMBER();
    END CATCH;
    EXEC test.sp_AssertEgal 50042, @err, N'Allocation au-delà du plancher refusée';
    DECLARE @v1 DECIMAL(14,4) = (SELECT volume_actuel_mm3 FROM hydro.Barrage WHERE id_barrage = 3);
    EXEC test.sp_AssertEgal @v0, @v1, N'ROLLBACK : le volume du barrage ne doit pas avoir changé';
    DECLARE @j INT = (SELECT COUNT(*) FROM audit.Journal_Operation WHERE operation = 'ALLOCATION_REFUSEE');
    EXEC test.sp_AssertVrai @j, N'Le refus doit être journalisé malgré le ROLLBACK';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Allocation_EauPotableAcceptee
AS
BEGIN
    DECLARE @v0 DECIMAL(14,4) = (SELECT volume_actuel_mm3 FROM hydro.Barrage WHERE id_barrage = 3);
    DECLARE @zone INT = (SELECT id_zone FROM distrib.Zone_Consommation WHERE nom = N'Grand Agadir');
    EXEC pilotage.sp_AllouerEau @id_barrage = 3, @id_zone = @zone, @volume_m3 = 20000, @date = '20261122', @afficher = 0;
    DECLARE @preleve DECIMAL(14,4) = @v0 - (SELECT volume_actuel_mm3 FROM hydro.Barrage WHERE id_barrage = 3);
    EXEC test.sp_AssertEgal 0.0200, @preleve, N'20 000 m³ = 0,02 Mm³ prélevés';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Saisie_PluieInvalide
AS
BEGIN
    DECLARE @err INT = 0;
    BEGIN TRY
        EXEC hydro.sp_AjouterMesurePluie @id_station = 1, @date = '20261122', @pluie_mm = 900;
    END TRY
    BEGIN CATCH
        SET @err = ERROR_NUMBER();
    END CATCH;
    EXEC test.sp_AssertEgal 50010, @err, N'900 mm de pluie doit être rejeté';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Saisie_ConsommationEnDouble
AS
BEGIN
    DECLARE @err INT = 0, @d DATE = (SELECT MAX(date_conso) FROM distrib.Consommation_Quotidienne WHERE id_zone = 1);
    BEGIN TRY
        EXEC distrib.sp_EnregistrerConsommation @id_zone = 1, @date = @d, @volume_m3 = 1000;
    END TRY
    BEGIN CATCH
        SET @err = ERROR_NUMBER();
    END CATCH;
    EXEC test.sp_AssertEgal 50022, @err, N'Double saisie refusée';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Rationnement_BarrageCritique
AS
BEGIN
    UPDATE hydro.Barrage SET volume_actuel_mm3 = capacite_mm3 * 0.10 WHERE id_barrage = 3;
    DECLARE @r INT = (SELECT id_region FROM ref.Region WHERE code = 'SMA');
    EXEC pilotage.sp_PlanRationnement @id_region = @r, @date = '20261122', @afficher = 0;
    DECLARE @indus DECIMAL(3,2) = (SELECT coef_restriction FROM distrib.Zone_Consommation WHERE type_zone = 'Industrielle');
    DECLARE @ville DECIMAL(3,2) = (SELECT coef_restriction FROM distrib.Zone_Consommation WHERE nom = N'Grand Agadir');
    EXEC test.sp_AssertEgal 0.80, @indus, N'Industrie à 80 % quand le barrage est critique';
    EXEC test.sp_AssertEgal 0.90, @ville, N'Eau potable à 90 % quand le barrage est critique';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Dessalement_RespecteLaCapacite
AS
BEGIN
    UPDATE hydro.Barrage SET volume_actuel_mm3 = capacite_mm3 * 0.10 WHERE id_barrage = 3;
    DECLARE @r INT = (SELECT id_region FROM ref.Region WHERE code = 'SMA'), @v DECIMAL(14,2), @c DECIMAL(16,2);
    DECLARE @cap DECIMAL(14,2) = (SELECT SUM(capacite_m3_jour) FROM mer.Station_Dessalement WHERE id_region = @r);
    DECLARE @j DATE = DATEADD(DAY, 1, (SELECT MAX(date_conso) FROM distrib.Consommation_Quotidienne));
    EXEC pilotage.sp_PlanifierDessalement @id_region = @r, @date_cible = @j,
         @volume_recommande_m3 = @v OUTPUT, @cout_estime_dh = @c OUTPUT, @afficher = 0;
    DECLARE @ok BIT = CASE WHEN @v > 0 AND @v <= @cap AND @c > 0 THEN 1 ELSE 0 END;
    EXEC test.sp_AssertVrai @ok, N'Volume planifié > 0 et <= capacité, coût > 0';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Scenario_RefuseDansUneTransaction
AS
BEGIN
    DECLARE @err INT = 0;
    BEGIN TRY
        EXEC pilotage.sp_SimulerScenario @nom = N'test', @nb_jours = 30, @afficher = 0;
    END TRY
    BEGIN CATCH
        SET @err = ERROR_NUMBER();
    END CATCH;
    EXEC test.sp_AssertEgal 50110, @err, N'Le scénario doit refuser de tourner dans une transaction ouverte';
END;
GO

CREATE OR ALTER PROCEDURE test.t_KPI_TauxRemplissageCoherent
AS
BEGIN
    DECLARE @d DATE = (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage);
    EXEC pilotage.sp_CalculerKPI @date = @d;
    DECLARE @t DECIMAL(18,4) = (SELECT valeur FROM pilotage.KPI_Journalier WHERE date_kpi = @d AND code_kpi = 'TAUX_REMPLISSAGE' AND perimetre = 'NATIONAL');
    DECLARE @ok BIT = CASE WHEN @t BETWEEN 0 AND 100 THEN 1 ELSE 0 END;
    EXEC test.sp_AssertVrai @ok, N'Taux de remplissage national entre 0 et 100 %';
END;
GO

CREATE OR ALTER PROCEDURE test.t_IA_ImportJSONPrevisions
AS
BEGIN
    DECLARE @id INT;
    EXEC ia.sp_EnregistrerEntrainement @code_modele = 'MLP_CONSO', @duree_s = 1, @nb_epoques = 1, @nb_app = 1, @nb_test = 1,
         @hyperparametres = N'{"test":true}', @metriques = N'{"metrique_principale":"MAPE"}', @en_production = 0,
         @id_entrainement = @id OUTPUT;
    DECLARE @json NVARCHAR(MAX) = CONCAT(N'[{"type_prevision":"CONSOMMATION","id_objet":1,"date_cible":"2030-01-01","valeur":123.4,"id_entrainement":', @id,
                                         N'},{"type_prevision":"CONSOMMATION","id_objet":2,"date_cible":"2030-01-01","valeur":567.8,"id_entrainement":', @id, N'}]');
    CREATE TABLE #r (n INT);
    INSERT INTO #r EXEC ia.sp_EnregistrerPrevisions @json = @json;
    DECLARE @n INT = (SELECT COUNT(*) FROM ia.Prevision WHERE id_entrainement = @id);
    EXEC test.sp_AssertEgal 2, @n, N'Deux prévisions importées depuis le JSON';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Orchestrateur_ToutesLesEtapesReussissent
AS
BEGIN
    EXEC pilotage.sp_TraitementQuotidien @afficher = 0;
    DECLARE @lot UNIQUEIDENTIFIER = (SELECT TOP (1) id_lot FROM audit.Execution_Traitement ORDER BY id_execution DESC);
    DECLARE @echecs INT = (SELECT COUNT(*) FROM audit.Execution_Traitement WHERE id_lot = @lot AND statut <> 'SUCCES');
    DECLARE @etapes INT = (SELECT COUNT(*) FROM audit.Execution_Traitement WHERE id_lot = @lot);
    DECLARE @attendues INT = (SELECT COUNT(*) FROM audit.Etape_Traitement WHERE active = 1);
    EXEC test.sp_AssertEgal 0, @echecs, N'Étapes en échec';
    EXEC test.sp_AssertEgal @attendues, @etapes, N'Nombre d''étapes exécutées';
END;
GO

/* =====================================================================================
   4. TESTS — triggers et règles d'intégrité
   ===================================================================================== */
CREATE OR ALTER PROCEDURE test.t_Trigger_AlerteCrue
AS
BEGIN
    EXEC hydro.sp_AjouterMesurePluie @id_station = 3, @date = '20300101', @pluie_mm = 85, @temperature_c = 10;
    DECLARE @n INT = (SELECT COUNT(*) FROM pilotage.Alerte WHERE categorie = 'CRUE' AND niveau = 'Critique' AND date_concernee = '20300101');
    EXEC test.sp_AssertEgal 1, @n, N'85 mm => une alerte crue critique';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Trigger_Surconsommation
AS
BEGIN
    EXEC distrib.sp_EnregistrerConsommation @id_zone = 1, @date = '20300101', @volume_m3 = 1300000;
    DECLARE @n INT = (SELECT COUNT(*) FROM pilotage.Alerte WHERE categorie = 'SURCONSOMMATION' AND niveau = 'Critique' AND date_concernee = '20300101');
    EXEC test.sp_AssertEgal 1, @n, N'Consommation = 2 x quota => alerte critique';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Trigger_SuppressionHistoriqueBloquee
AS
BEGIN
    DECLARE @avant INT = (SELECT COUNT(*) FROM hydro.Mesure_Barrage);
    DELETE FROM hydro.Mesure_Barrage WHERE id_barrage = 1;
    DECLARE @apres INT = (SELECT COUNT(*) FROM hydro.Mesure_Barrage);
    EXEC test.sp_AssertEgal @avant, @apres, N'Aucune mesure ne doit être supprimée';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Trigger_ContaminationOuvreIntervention
AS
BEGIN
    DECLARE @p INT = (SELECT id_point FROM qualite.Point_Controle WHERE code = 'Q-CAS-R1');
    EXEC qualite.sp_EnregistrerAnalyse @id_point = @p, @date = '20300101', @ph = 7.4, @turbidite_ntu = 1, @chlore_mgl = 0.4,
         @nitrates_mgl = 20, @conductivite_uscm = 1000, @temperature_c = 18, @coliformes_ufc = 5;
    DECLARE @s VARCHAR(16) = (SELECT statut FROM qualite.Analyse WHERE id_point = @p AND date_prelevement = '20300101');
    EXEC test.sp_AssertEgal 'NON_CONFORME', @s, N'Statut de l''analyse';
    DECLARE @i INT = (SELECT COUNT(*) FROM pilotage.Intervention WHERE id_point = @p AND type_intervention = 'QUALITE' AND priorite = 1 AND statut = 'Ouverte');
    DECLARE @ok BIT = CASE WHEN @i >= 1 THEN 1 ELSE 0 END;
    EXEC test.sp_AssertVrai @ok, N'Une intervention urgente doit être ouverte';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Trigger_AnalyseEnAttenteLabo
AS
BEGIN
    DECLARE @p INT = (SELECT id_point FROM qualite.Point_Controle WHERE code = 'Q-CAS-ST');
    EXEC qualite.sp_EnregistrerAnalyse @id_point = @p, @date = '20300101', @ph = 7.4, @turbidite_ntu = 0.5, @chlore_mgl = 0.6,
         @nitrates_mgl = 15, @conductivite_uscm = 1000, @temperature_c = 18, @coliformes_ufc = NULL;
    DECLARE @s VARCHAR(16) = (SELECT statut FROM qualite.Analyse WHERE id_point = @p AND date_prelevement = '20300101');
    EXEC test.sp_AssertEgal 'EN_ATTENTE_LABO', @s, N'Sans résultat bactériologique, l''analyse reste en attente';
    EXEC qualite.sp_SaisirResultatLabo @id_point = @p, @date = '20300101', @coliformes_ufc = 0;
    SET @s = (SELECT statut FROM qualite.Analyse WHERE id_point = @p AND date_prelevement = '20300101');
    EXEC test.sp_AssertEgal 'CONFORME', @s, N'Après résultat négatif, l''analyse devient conforme';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Trigger_InterventionNonReouvrable
AS
BEGIN
    DECLARE @id BIGINT, @err INT = 0;
    EXEC pilotage.sp_OuvrirIntervention @type = 'MAINTENANCE', @priorite = 3, @id_region = 1, @description = N'test',
         @id_intervention = @id OUTPUT;
    EXEC pilotage.sp_ChangerStatutIntervention @id_intervention = @id, @statut = 'Cloturee', @rapport = N'ok';
    BEGIN TRY
        EXEC pilotage.sp_ChangerStatutIntervention @id_intervention = @id, @statut = 'Ouverte';
    END TRY
    BEGIN CATCH
        SET @err = ERROR_NUMBER();
    END CATCH;
    EXEC test.sp_AssertEgal 50080, @err, N'Réouverture interdite';
END;
GO

/* =====================================================================================
   4 bis. TESTS — modules avancés (fichier 11)
   ===================================================================================== */
CREATE OR ALTER PROCEDURE test.t_SPI_CategoriesOMM
AS
BEGIN
    DECLARE @a NVARCHAR(30) = hydro.fn_ClasseSPI(-2.10), @b NVARCHAR(30) = hydro.fn_ClasseSPI(0), @c NVARCHAR(30) = hydro.fn_ClasseSPI(1.60),
            @d NVARCHAR(30) = hydro.fn_ClasseSPI(-1.20);
    EXEC test.sp_AssertEgal N'Extrêmement sec', @a, N'SPI -2,1';
    EXEC test.sp_AssertEgal N'Proche de la normale', @b, N'SPI 0';
    EXEC test.sp_AssertEgal N'Très humide', @c, N'SPI 1,6';
    EXEC test.sp_AssertEgal N'Modérément sec', @d, N'SPI -1,2';
END;
GO

CREATE OR ALTER PROCEDURE test.t_SPI_PluieNormaleDonneZero
AS
BEGIN
    -- région fictive : normale 90 mm/mois ; pluie observée = exactement la normale journalisée -> SPI = 0
    INSERT INTO ref.Region (code, nom) VALUES ('TST', N'Région de test');
    DECLARE @r INT = SCOPE_IDENTITY();
    INSERT INTO ref.Normale_Pluie (id_region, mois, pluie_normale_mm)
    SELECT @r, m, 90 FROM (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12)) v(m);
    INSERT INTO hydro.Station_Meteo (nom, id_region) VALUES (N'Station de test', @r);
    DECLARE @s INT = SCOPE_IDENTITY();
    INSERT INTO hydro.Pluviometrie (id_station, date_mesure, pluie_mm)
    SELECT @s, c.date_jour, 90.0 / DAY(EOMONTH(c.date_jour)) FROM ref.Calendrier c WHERE c.date_jour BETWEEN '20270101' AND '20270331';
    DECLARE @spi DECIMAL(5,2) = hydro.fn_SPI(@r, '20270331', 3);
    DECLARE @ok BIT = CASE WHEN ABS(@spi) <= 0.02 THEN 1 ELSE 0 END;
    EXEC test.sp_AssertVrai @ok, N'Une pluie égale à la normale doit donner un SPI proche de 0';
END;
GO

CREATE OR ALTER PROCEDURE test.t_ILI_FormuleIWA
AS
BEGIN
    -- Lm = 100 km, Nc = 1 000, Lp = 10 km, P = 3 bar = 30,6 m -> UARL = (1 800 + 800 + 250) x 30,6 = 87 210 L/j
    -- facturé 1 000 m³, apparentes 3 % = 30 m³, pertes réelles = 2 x UARL = 174,42 m³ -> ILI = 2,00
    INSERT INTO distrib.Secteur_Reseau (code, nom, id_zone, part_zone_pct, longueur_reseau_km, taux_pertes_base, mnf_ref_m3h, pression_ref_bar, nb_branchements)
    VALUES ('TST-ILI', N'Secteur de test', 1, 1, 100, 0.2, 10, 3, 1000);
    DECLARE @s INT = SCOPE_IDENTITY();
    INSERT INTO distrib.Mesure_Secteur (id_secteur, date_mesure, volume_injecte_m3, volume_facture_m3, debit_nocturne_min_m3h, pression_moy_bar)
    VALUES (@s, '20300101', 1204.42, 1000, 10, 3);
    DECLARE @ili DECIMAL(8,2) = distrib.fn_ILI(@s, '20300101', '20300101');
    EXEC test.sp_AssertEgal 2.00, @ili, N'ILI = CARL / UARL';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Transferts_RespectentCapaciteEtCourbe
AS
BEGIN
    DECLARE @am INT = (SELECT id_barrage FROM hydro.Barrage WHERE nom = N'Al Massira'),
            @beo INT = (SELECT id_barrage FROM hydro.Barrage WHERE nom = N'Bin El Ouidane'),
            @d DATE = (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage);
    DECLARE @cible_am DECIMAL(5,2) = (SELECT taux_cible_pct FROM hydro.Courbe_Gestion WHERE id_barrage = @am AND mois = MONTH(@d));
    DECLARE @cible_beo DECIMAL(5,2) = (SELECT taux_cible_pct FROM hydro.Courbe_Gestion WHERE id_barrage = @beo AND mois = MONTH(@d));
    UPDATE hydro.Barrage SET volume_actuel_mm3 = capacite_mm3 * (@cible_am + 15) / 100 WHERE id_barrage = @am;    -- donneur
    UPDATE hydro.Barrage SET volume_actuel_mm3 = capacite_mm3 * (@cible_beo - 10) / 100 WHERE id_barrage = @beo;  -- receveur
    DECLARE @v0 DECIMAL(14,4) = (SELECT volume_actuel_mm3 FROM hydro.Barrage WHERE id_barrage = @beo);
    EXEC pilotage.sp_OptimiserTransferts @date = @d, @executer = 1, @afficher = 0;
    DECLARE @recu DECIMAL(14,4) = (SELECT volume_actuel_mm3 FROM hydro.Barrage WHERE id_barrage = @beo) - @v0;
    DECLARE @cap DECIMAL(14,4) = (SELECT SUM(capacite_mm3_jour) * ref.fn_Param('HORIZON_TRANSFERT_JOURS') FROM hydro.Liaison_Transfert WHERE id_barrage_cible = @beo);
    DECLARE @taux_am DECIMAL(6,2) = (SELECT taux_pct FROM hydro.Barrage WHERE id_barrage = @am);
    DECLARE @ok1 BIT = CASE WHEN @recu > 0 AND @recu <= @cap + 0.001 THEN 1 ELSE 0 END,
            @ok2 BIT = CASE WHEN @taux_am >= @cible_am + ref.fn_Param('MARGE_DONNEUR_PCT') - 0.01 THEN 1 ELSE 0 END;
    EXEC test.sp_AssertVrai @ok1, N'Le receveur reçoit de l''eau, sans dépasser la capacité des liaisons';
    EXEC test.sp_AssertVrai @ok2, N'Le donneur reste au-dessus de sa courbe + marge';
END;
GO

CREATE OR ALTER PROCEDURE test.t_PlanHebdomadaire_7Jours
AS
BEGIN
    DECLARE @id INT, @r INT = (SELECT id_region FROM ref.Region WHERE code = 'SMA'),
            @j DATE = DATEADD(DAY, 1, (SELECT MAX(date_conso) FROM distrib.Consommation_Quotidienne));
    EXEC ia.sp_EnregistrerEntrainement @code_modele = 'TRANSFO_CONSO_7J', @duree_s = 1, @nb_epoques = 1, @nb_app = 1, @nb_test = 1,
         @hyperparametres = N'{}', @metriques = N'{"metrique_principale":"test"}', @en_production = 1, @id_entrainement = @id OUTPUT;
    INSERT INTO ia.Prevision (type_prevision, id_objet, date_cible, valeur, borne_basse, borne_haute, id_entrainement)
    SELECT 'CONSO_7J', z.id_zone, DATEADD(DAY, h.h, @j), z.besoin_ref_m3_jour, z.besoin_ref_m3_jour * 0.9, z.besoin_ref_m3_jour * 1.2, @id
    FROM distrib.Zone_Consommation z CROSS JOIN (VALUES (0),(1),(2),(3),(4),(5),(6)) h(h)
    WHERE z.id_region = @r;
    CREATE TABLE #p1 (jour INT, date_cible DATE, besoin_m3 DECIMAL(14,2), dessalement_m3 DECIMAL(14,2), cout_dh DECIMAL(16,2));
    EXEC pilotage.sp_PlanHebdomadaireDessalement @id_region = @r, @quantile = 'Q90', @afficher = 0;
    DECLARE @n INT = (SELECT COUNT(DISTINCT pd.date_prod) FROM mer.Production_Dessalement pd
                      JOIN mer.Station_Dessalement sd ON sd.id_station_dess = pd.id_station_dess
                      WHERE sd.id_region = @r AND pd.statut = 'Planifiee' AND pd.date_prod BETWEEN @j AND DATEADD(DAY, 6, @j));
    EXEC test.sp_AssertEgal 7, @n, N'Une production planifiée par jour sur 7 jours';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Derive_AlerteSiErreurExplose
AS
BEGIN
    DECLARE @id INT, @d DATE = (SELECT MAX(date_conso) FROM distrib.Consommation_Quotidienne);
    EXEC ia.sp_EnregistrerEntrainement @code_modele = 'MLP_CONSO', @duree_s = 1, @nb_epoques = 1, @nb_app = 1, @nb_test = 1,
         @hyperparametres = N'{}', @metriques = N'{"metrique_principale":"MAPE (%)","mape_reference_derive":2.0}', @en_production = 1,
         @id_entrainement = @id OUTPUT;
    -- prévisions fausses de 50 % sur les 10 derniers jours -> erreur récente 25 fois l'erreur de test
    INSERT INTO ia.Prevision (type_prevision, id_objet, date_cible, valeur, id_entrainement)
    SELECT 'CONSOMMATION', c.id_zone, c.date_conso, c.volume_m3 * 1.5, @id
    FROM distrib.Consommation_Quotidienne c WHERE c.date_conso > DATEADD(DAY, -10, @d);
    UPDATE pilotage.Alerte SET traitee = 1 WHERE categorie = 'DERIVE_MODELE';
    EXEC ia.sp_SurveillerDerive @date = @d, @afficher = 0;
    DECLARE @n INT = (SELECT COUNT(*) FROM pilotage.Alerte WHERE categorie = 'DERIVE_MODELE' AND traitee = 0 AND message LIKE N'Modèle MLP_CONSO%');
    EXEC test.sp_AssertEgal 1, @n, N'Une alerte de dérive doit être levée';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Compteurs_ImportEtControlesPriorises
AS
BEGIN
    DECLARE @id INT;
    EXEC ia.sp_EnregistrerEntrainement @code_modele = 'AE_COMPTEURS', @duree_s = 1, @nb_epoques = 1, @nb_app = 1, @nb_test = 1,
         @hyperparametres = N'{}', @metriques = N'{"metrique_principale":"test"}', @en_production = 1, @id_entrainement = @id OUTPUT;
    DELETE a FROM pilotage.Affectation a JOIN pilotage.Intervention i ON i.id_intervention = a.id_intervention WHERE i.type_intervention = 'COMPTEUR';
    DELETE FROM pilotage.Intervention WHERE type_intervention = 'COMPTEUR';
    DECLARE @json NVARCHAR(MAX) = (SELECT TOP (3) id_abonne, 5.0 AS score, 1.0 AS seuil, 1 AS segment,
                                          'COMPTEUR_BLOQUE' AS anomalie_probable, 100.0 * id_abonne AS perte_estimee_dh, @id AS id_entrainement
                                   FROM distrib.Abonne ORDER BY id_abonne FOR JSON PATH);
    CREATE TABLE #r (n INT);
    INSERT INTO #r EXEC ia.sp_EnregistrerScoresAbonnes @json = @json;
    EXEC ia.sp_TraiterSuspectsCompteurs @date = '20300101', @afficher = 0;
    DECLARE @n INT = (SELECT COUNT(*) FROM pilotage.Intervention WHERE type_intervention = 'COMPTEUR');
    DECLARE @premier INT = (SELECT TOP (1) id_abonne FROM pilotage.Intervention WHERE type_intervention = 'COMPTEUR' ORDER BY id_intervention);
    DECLARE @attendu INT = (SELECT MAX(id_abonne) FROM (SELECT TOP (3) id_abonne FROM distrib.Abonne ORDER BY id_abonne) t);
    EXEC test.sp_AssertEgal 3, @n, N'Trois contrôles ouverts';
    EXEC test.sp_AssertEgal @attendu, @premier, N'Le contrôle le plus rentable (perte la plus élevée) est ouvert en premier';
END;
GO

/* =====================================================================================
   4 ter. TESTS — version 2.2 (agriculture, mix, crues, envasement, Monte-Carlo, tournées, carbone)
   ===================================================================================== */
CREATE OR ALTER PROCEDURE test.t_FAO56_Exemple8_Rayonnement
AS
BEGIN
    -- FAO-56, exemple 8 : 3 septembre, latitude 20° Sud -> Ra = 32,2 MJ/m²/jour
    DECLARE @ra FLOAT = hydro.fn_RayonnementExtraterrestre(-20, '20260903');
    DECLARE @ok BIT = CASE WHEN ABS(@ra - 32.2) <= 0.2 THEN 1 ELSE 0 END;
    EXEC test.sp_AssertVrai @ok, N'Rayonnement extraterrestre conforme à l''exemple 8 de la FAO (32,2)';
END;
GO

CREATE OR ALTER PROCEDURE test.t_ET0_OrdreDeGrandeurEte
AS
BEGIN
    DECLARE @ete DECIMAL(6,2) = hydro.fn_ET0_Hargreaves(30.4, '20260715', 26, 12),
            @hiver DECIMAL(6,2) = hydro.fn_ET0_Hargreaves(30.4, '20260115', 13, 12);
    DECLARE @ok BIT = CASE WHEN @ete BETWEEN 4 AND 9 AND @hiver BETWEEN 1 AND 4 AND @ete > 2 * @hiver THEN 1 ELSE 0 END;
    EXEC test.sp_AssertVrai @ok, N'ET0 : 4 à 9 mm/j en été, 1 à 4 mm/j en hiver à Agadir';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Mix_OrdreDeMeriteEtCapacites
AS
BEGIN
    DECLARE @r INT = (SELECT id_region FROM ref.Region WHERE code = 'SMA');
    CREATE TABLE #mix (source NVARCHAR(80), type_source VARCHAR(15), cout_dh_m3 DECIMAL(6,2), disponible_soutenable_m3 DECIMAL(14,0),
                       vers_eau_potable_m3 DECIMAL(14,0), vers_irrigation_m3 DECIMAL(14,0), cout_dh DECIMAL(14,0));
    INSERT INTO #mix EXEC pilotage.sp_OptimiserMix @id_region = @r, @afficher = 2;
    DECLARE @depasse INT = (SELECT COUNT(*) FROM #mix WHERE vers_eau_potable_m3 + vers_irrigation_m3 > disponible_soutenable_m3 + 1);
    DECLARE @reuse_potable INT = (SELECT COUNT(*) FROM #mix WHERE type_source = 'REUTILISATION' AND vers_eau_potable_m3 > 0);
    -- une source plus chère n'est utilisée pour l'eau potable que si les moins chères sont saturées
    DECLARE @desordre INT = (SELECT COUNT(*) FROM #mix cher JOIN #mix bon ON bon.cout_dh_m3 < cher.cout_dh_m3
                             WHERE cher.vers_eau_potable_m3 > 0 AND bon.type_source <> 'REUTILISATION'
                               AND bon.vers_eau_potable_m3 + 1 < bon.disponible_soutenable_m3);
    EXEC test.sp_AssertEgal 0, @depasse, N'Aucune source au-delà de sa capacité soutenable';
    EXEC test.sp_AssertEgal 0, @reuse_potable, N'Les eaux usées ne vont jamais à l''eau potable';
    EXEC test.sp_AssertEgal 0, @desordre, N'Ordre de mérite respecté (moins cher d''abord)';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Crue_LacherPreventifSiBarragePlein
AS
BEGIN
    DECLARE @d DATE = (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage);
    UPDATE hydro.Barrage SET volume_actuel_mm3 = capacite_mm3 * 0.995 WHERE nom = N'Bin El Ouidane';
    DELETE FROM pilotage.Alerte WHERE categorie = 'CRUE' AND date_concernee = @d;
    EXEC pilotage.sp_RecommanderLachersPreventifs @date = @d, @afficher = 0;
    DECLARE @n INT = (SELECT COUNT(*) FROM pilotage.Alerte a JOIN hydro.Barrage b ON b.id_barrage = a.id_barrage
                      WHERE a.categorie = 'CRUE' AND a.date_concernee = @d AND b.nom = N'Bin El Ouidane' AND a.message LIKE N'%préventif%');
    EXEC test.sp_AssertEgal 1, @n, N'Un barrage presque plein doit déclencher un lâcher préventif';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Envasement_Projection
AS
BEGIN
    DECLARE @dans20 DECIMAL(10,1), @actuelle DECIMAL(10,2), @annees DECIMAL(6,0);
    SELECT @dans20 = capacite_dans_20_ans_mm3, @actuelle = capacite_actuelle_mm3, @annees = annees_avant_moitie_capacite
    FROM hydro.vw_Envasement WHERE barrage = N'Al Massira';
    -- 0,5 %/an pendant 20 ans : capacité x 0,995^20 ≈ 0,9046
    DECLARE @ok BIT = CASE WHEN ABS(@dans20 / @actuelle - 0.9046) < 0.001 AND @annees > 0 THEN 1 ELSE 0 END;
    EXEC test.sp_AssertVrai @ok, N'Projection d''envasement à 20 ans (0,5 %/an composé)';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Tournees_RespectentLesHeures
AS
BEGIN
    DECLARE @r INT = (SELECT id_region FROM ref.Region WHERE code = 'CAS'), @i INT = 0;
    -- état maîtrisé : on part d'une file vide (annulé à la fin du test)
    UPDATE pilotage.Intervention SET statut = 'Cloturee', date_cloture = SYSDATETIME() WHERE statut <> 'Cloturee';
    WHILE @i < 12
    BEGIN
        INSERT INTO pilotage.Intervention (type_intervention, priorite, id_region, description, volume_perdu_estime_m3)
        VALUES ('FUITE', 2, @r, N'test', 100 * @i);
        SET @i += 1;
    END;
    EXEC pilotage.sp_PlanifierTournees @date = '20300101', @afficher = 0;
    DECLARE @dep_region INT = (SELECT COUNT(*) FROM (SELECT e.id_region, SUM(a.heures) h FROM pilotage.Affectation a
                               JOIN pilotage.Equipe e ON e.id_equipe = a.id_equipe WHERE a.date_affectation = '20300101' GROUP BY e.id_region) x
                               JOIN (SELECT id_region, SUM(heures_jour) cap FROM pilotage.Equipe GROUP BY id_region) c ON c.id_region = x.id_region
                               WHERE x.h > c.cap);
    DECLARE @dep_equipe INT = (SELECT COUNT(*) FROM (SELECT a.id_equipe, SUM(a.heures) h FROM pilotage.Affectation a
                               WHERE a.date_affectation = '20300101' GROUP BY a.id_equipe) x
                               JOIN pilotage.Equipe e ON e.id_equipe = x.id_equipe WHERE x.h > e.heures_jour);
    DECLARE @n INT = (SELECT COUNT(*) FROM pilotage.Affectation WHERE date_affectation = '20300101');
    EXEC test.sp_AssertEgal 0, @dep_region, N'Heures planifiées <= heures disponibles de la région';
    EXEC test.sp_AssertEgal 0, @dep_equipe, N'Aucune équipe au-delà de sa journée';
    -- une fuite (6 h) ne se partage pas entre équipes : 3 équipes de 8 h = exactement 3 fuites
    EXEC test.sp_AssertEgal 3, @n, N'Une fuite de 6 h par équipe de 8 h (rangement en boîtes, pas de découpage)';
END;
GO

CREATE OR ALTER PROCEDURE test.t_MonteCarlo_RefuseDansUneTransaction
AS
BEGIN
    DECLARE @err INT = 0;
    BEGIN TRY
        EXEC pilotage.sp_MonteCarloSecheresse @nom = N'test', @nb_tirages = 2, @nb_jours = 10, @afficher = 0;
    END TRY
    BEGIN CATCH
        SET @err = ERROR_NUMBER();
    END CATCH;
    EXEC test.sp_AssertEgal 50113, @err, N'Monte-Carlo refusé dans une transaction ouverte';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Carbone_DessalementRenouvelable
AS
BEGIN
    DECLARE @co2 DECIMAL(12,1) = (SELECT co2_tonnes FROM pilotage.vw_EnergieCarbone WHERE ouvrage = N'Station de dessalement de Casablanca');
    EXEC test.sp_AssertEgal 0.0, @co2, N'Une station alimentée à 100 % en renouvelable n''émet pas de CO2 (scope 2)';
END;
GO

/* =====================================================================================
   4 quater. TESTS — version 2.3 (graphe, notifications)
   ===================================================================================== */
CREATE OR ALTER PROCEDURE test.t_Rejeu_IdempotentAvecTourneesEtNotifications
AS
BEGIN
    -- régression : le rejeu supprime ses anciennes décisions, y compris quand des tournées et des
    -- notifications y font référence (erreur 547 corrigée). Sans scores IA (avant l'entraînement), rien à tester.
    IF NOT EXISTS (SELECT 1 FROM ia.Score_Anomalie sa JOIN ia.Entrainement e ON e.id_entrainement = sa.id_entrainement AND e.en_production = 1)
        RETURN;
    CREATE TABLE #r1 (secteur VARCHAR(12), date_debut DATE, date_fin DATE, duree_j INT, debit_m3h DECIMAL(8,2), premiere DATE, delai INT, resultat NVARCHAR(20));
    CREATE TABLE #s1 (alertes INT, vraies INT, fausses INT, pertes DECIMAL(14,0));
    EXEC ia.sp_RejouerDetection @nb_jours = 30, @afficher = 0;
    EXEC pilotage.sp_PlanifierTournees @date = '20300101', @afficher = 0;
    DECLARE @a1 INT = (SELECT COUNT(*) FROM pilotage.Alerte WHERE categorie = 'FUITE_SUSPECTEE');
    EXEC ia.sp_RejouerDetection @nb_jours = 30, @afficher = 0;           -- ne doit pas échouer (FK)
    DECLARE @a2 INT = (SELECT COUNT(*) FROM pilotage.Alerte WHERE categorie = 'FUITE_SUSPECTEE');
    EXEC test.sp_AssertEgal @a1, @a2, N'Deux rejeux successifs donnent le même nombre d''alertes de fuite';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Graphe_CoherentAvecCTE
AS
BEGIN
    -- deux technologies (tables de graphe / CTE récursive) doivent trouver les mêmes ouvrages en aval
    DECLARE @id INT = (SELECT id_ouvrage FROM distrib.Ouvrage WHERE code = 'ST-CASA');
    CREATE TABLE #c (depart VARCHAR(20), arrivee VARCHAR(20), type_arrivee VARCHAR(20), population_arrivee INT, nb_sauts INT, chemin NVARCHAR(4000));
    INSERT INTO #c EXEC distrib.sp_CheminsDepuis @code = 'ST-CASA';
    DECLARE @graphe INT = (SELECT COUNT(DISTINCT arrivee) FROM #c);
    DECLARE @cte INT = (SELECT COUNT(*) FROM distrib.fn_OuvragesImpactes(@id));
    EXEC test.sp_AssertEgal @cte, @graphe, N'Même nombre d''ouvrages en aval par le graphe et par la CTE';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Graphe_ProvenanceSecteurAnfa
AS
BEGIN
    CREATE TABLE #p (secteur VARCHAR(20), source VARCHAR(20), type_source VARCHAR(20), nb_sauts INT, chemin NVARCHAR(4000));
    INSERT INTO #p EXEC distrib.sp_ProvenanceSecteurs @secteur = 'CAS-ANFA';
    DECLARE @n INT = (SELECT COUNT(*) FROM #p WHERE source IN ('B-MASSIRA', 'D-CASA'));
    EXEC test.sp_AssertEgal 2, @n, N'Anfa est alimenté par le barrage Al Massira et par le dessalement';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Notification_AlerteCritiqueRoutee
AS
BEGIN
    DECLARE @r INT = (SELECT id_region FROM ref.Region WHERE code = 'SMA'), @id BIGINT;
    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, message) VALUES ('20300101', 'SECHERESSE', 'Critique', @r, N'test');
    SET @id = SCOPE_IDENTITY();
    DECLARE @n INT = (SELECT COUNT(*) FROM pilotage.Notification WHERE id_alerte = @id);
    EXEC test.sp_AssertEgal 3, @n, N'Direction générale + astreinte Souss + supervision';
    EXEC pilotage.sp_EnvoyerNotifications @taille_lot = 1000, @afficher = 0;
    DECLARE @restantes INT = (SELECT COUNT(*) FROM pilotage.Notification WHERE id_alerte = @id AND statut <> 'ENVOYEE');
    EXEC test.sp_AssertEgal 0, @restantes, N'La file est vidée par l''envoi';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Notification_FiltreNiveauEtRegion
AS
BEGIN
    DECLARE @r INT = (SELECT id_region FROM ref.Region WHERE code = 'CAS'), @id BIGINT;
    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, message) VALUES ('20300101', 'SECHERESSE', 'Info', @r, N'test');
    SET @id = SCOPE_IDENTITY();
    DECLARE @n INT = (SELECT COUNT(*) FROM pilotage.Notification WHERE id_alerte = @id);
    EXEC test.sp_AssertEgal 1, @n, N'Une alerte « Info » de Casablanca ne va qu''à la salle de supervision';
END;
GO

/* =====================================================================================
   5. TESTS — sécurité
   ===================================================================================== */
CREATE OR ALTER PROCEDURE test.t_Securite_RLS_DecideurRegional
AS
BEGIN
    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, message)
    VALUES ('20300101', 'SECHERESSE', 'Info', 1, N'alerte Casablanca (test)'), ('20300101', 'SECHERESSE', 'Info', 3, N'alerte Souss (test)');
    DECLARE @hors_region INT, @sa_region INT;
    EXECUTE AS USER = 'u_decideur_souss';
        SELECT @hors_region = COUNT(*) FROM pilotage.Alerte WHERE id_region <> 3;
        -- jointure avec le référentiel : le décideur doit pouvoir lire ref.Region (régression du scénario 16)
        SELECT @sa_region = COUNT(*) FROM pilotage.Alerte a JOIN ref.Region r ON r.id_region = a.id_region WHERE r.code = 'SMA';
    REVERT;
    EXEC test.sp_AssertEgal 0, @hors_region, N'Le décideur du Souss ne doit voir aucune alerte d''une autre région';
    DECLARE @ok BIT = CASE WHEN @sa_region >= 1 THEN 1 ELSE 0 END;
    EXEC test.sp_AssertVrai @ok, N'Le décideur du Souss doit voir les alertes de sa région';
END;
GO

CREATE OR ALTER PROCEDURE test.t_Securite_MasquageDonneesPersonnelles
AS
BEGIN
    DECLARE @cin VARCHAR(10), @vrai VARCHAR(10) = (SELECT TOP (1) cin FROM distrib.Abonne ORDER BY id_abonne);
    EXECUTE AS USER = 'u_analyste';
        SELECT TOP (1) @cin = cin FROM distrib.Abonne ORDER BY id_abonne;
    REVERT;
    EXEC test.sp_AssertEgal 'xxxx', @cin, N'Le CIN doit être masqué pour un analyste';
    DECLARE @ok BIT = CASE WHEN @vrai <> 'xxxx' THEN 1 ELSE 0 END;
    EXEC test.sp_AssertVrai @ok, N'Le CIN doit être lisible par le propriétaire de la base';
END;
GO
PRINT N'12 — Framework et tests unitaires créés.';
GO
EXEC test.sp_ExecuterTous;
GO

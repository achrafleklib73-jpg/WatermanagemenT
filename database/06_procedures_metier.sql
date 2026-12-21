/* =====================================================================================
   SIGIE — Fichier 06 : procédures stockées métier
   Notions : transactions imbricables (SAVE TRANSACTION + XACT_STATE), TRY/CATCH/THROW,
             journal d'erreurs centralisé, verrous UPDLOCK/HOLDLOCK, MERGE + OUTPUT $action,
             curseurs, paramètres OUTPUT, PIVOT, fonctions de fenêtre, FOR JSON,
             "gaps and islands", détection de valeurs aberrantes (z-score).

   Modèle de transaction utilisé (procédure appelable seule OU dans une transaction) :
       @tc = @@TRANCOUNT ; si 0 -> BEGIN TRAN, sinon SAVE TRAN <point>
       en cas d'erreur : transaction condamnée -> ROLLBACK complet
                         sinon -> ROLLBACK de la procédure seule (point de sauvegarde)
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO

/* =====================================================================================
   AUDIT
   ===================================================================================== */
-- À appeler dans un bloc CATCH : enregistre l'erreur courante
CREATE OR ALTER PROCEDURE audit.sp_LogErreur
    @contexte NVARCHAR(400) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO audit.Journal_Erreur (objet, numero, severite, ligne, message, contexte)
    VALUES (ERROR_PROCEDURE(), ERROR_NUMBER(), ERROR_SEVERITY(), ERROR_LINE(), ERROR_MESSAGE(), @contexte);
END;
GO

/* =====================================================================================
   RESSOURCES (hydro)
   ===================================================================================== */
-- Saisie d'un relevé de pluie : MERGE (insertion ou correction)
CREATE OR ALTER PROCEDURE hydro.sp_AjouterMesurePluie
    @id_station INT, @date DATE, @pluie_mm DECIMAL(6,2), @temperature_c DECIMAL(4,1) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @pluie_mm < 0 OR @pluie_mm > 500
        THROW 50010, N'Valeur de pluie invalide (doit être entre 0 et 500 mm).', 1;
    IF NOT EXISTS (SELECT 1 FROM hydro.Station_Meteo WHERE id_station = @id_station)
        THROW 50011, N'Station météo introuvable.', 1;

    MERGE hydro.Pluviometrie AS cible
    USING (SELECT @id_station AS id_station, @date AS date_mesure) AS src
       ON cible.id_station = src.id_station AND cible.date_mesure = src.date_mesure
    WHEN MATCHED THEN UPDATE SET pluie_mm = @pluie_mm, temperature_c = @temperature_c
    WHEN NOT MATCHED THEN INSERT (id_station, date_mesure, pluie_mm, temperature_c)
                          VALUES (@id_station, @date, @pluie_mm, @temperature_c);
END;
GO

-- Mesure quotidienne d'un barrage : volume(J) = volume(J-1) + apports - lâchers - évaporation
CREATE OR ALTER PROCEDURE hydro.sp_AjouterMesureBarrage
    @id_barrage INT, @date DATE, @apport_mm3 DECIMAL(12,4), @lacher_mm3 DECIMAL(12,4), @evaporation_mm3 DECIMAL(12,4) = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @tc INT = @@TRANCOUNT;
    DECLARE @volume DECIMAL(14,4), @capacite DECIMAL(10,2), @derniere_date DATE, @deversement DECIMAL(12,4) = 0;

    IF @apport_mm3 < 0 OR @lacher_mm3 < 0 OR @evaporation_mm3 < 0
        THROW 50030, N'Les volumes ne peuvent pas être négatifs.', 1;

    BEGIN TRY
        IF @tc = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION sp_MesureBarrage;

        -- UPDLOCK + HOLDLOCK : personne ne modifie ce barrage pendant le calcul du bilan
        SELECT @volume = volume_actuel_mm3, @capacite = capacite_mm3
        FROM hydro.Barrage WITH (UPDLOCK, HOLDLOCK) WHERE id_barrage = @id_barrage;
        IF @volume IS NULL
            THROW 50031, N'Barrage introuvable.', 1;

        SELECT @derniere_date = MAX(date_mesure) FROM hydro.Mesure_Barrage WHERE id_barrage = @id_barrage;
        IF @derniere_date IS NOT NULL AND @date <= @derniere_date
            THROW 50032, N'La date doit être postérieure à la dernière mesure du barrage.', 1;

        SET @volume = @volume + @apport_mm3 - @lacher_mm3 - @evaporation_mm3;
        IF @volume > @capacite          -- barrage plein : l'excédent passe par l'évacuateur de crue
            SELECT @deversement = @volume - @capacite, @volume = @capacite;
        IF @volume < 0                  -- on ne peut pas lâcher plus que le stock
            SELECT @lacher_mm3 = CASE WHEN @lacher_mm3 + @volume > 0 THEN @lacher_mm3 + @volume ELSE 0 END, @volume = 0;

        INSERT INTO hydro.Mesure_Barrage (id_barrage, date_mesure, volume_mm3, apport_mm3, lacher_mm3, evaporation_mm3, deversement_mm3)
        VALUES (@id_barrage, @date, @volume, @apport_mm3, @lacher_mm3, @evaporation_mm3, @deversement);
        UPDATE hydro.Barrage SET volume_actuel_mm3 = @volume WHERE id_barrage = @id_barrage;

        IF @tc = 0 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() = -1 OR (XACT_STATE() = 1 AND @tc = 0) ROLLBACK TRANSACTION;
        ELSE IF XACT_STATE() = 1 ROLLBACK TRANSACTION sp_MesureBarrage;
        THROW;
    END CATCH;
END;
GO

/* =====================================================================================
   DISTRIBUTION (distrib)
   ===================================================================================== */
CREATE OR ALTER PROCEDURE distrib.sp_EnregistrerConsommation
    @id_zone INT, @date DATE, @volume_m3 DECIMAL(14,2)
AS
BEGIN
    SET NOCOUNT ON;
    IF @volume_m3 < 0
        THROW 50020, N'Le volume consommé doit être positif.', 1;
    IF NOT EXISTS (SELECT 1 FROM distrib.Zone_Consommation WHERE id_zone = @id_zone)
        THROW 50021, N'Zone de consommation introuvable.', 1;
    IF EXISTS (SELECT 1 FROM distrib.Consommation_Quotidienne WHERE id_zone = @id_zone AND date_conso = @date)
        THROW 50022, N'La consommation de cette zone est déjà saisie pour cette date.', 1;

    INSERT INTO distrib.Consommation_Quotidienne (id_zone, date_conso, volume_m3) VALUES (@id_zone, @date, @volume_m3);
END;
GO

-- Facturation mensuelle de tous les abonnés (MERGE ensembliste + OUTPUT $action)
--   consommation = profil de l'abonné x saisonnalité du secteur (volumes facturés du mois)
CREATE OR ALTER PROCEDURE distrib.sp_GenererFactures
    @periode DATE, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET @periode = DATEFROMPARTS(YEAR(@periode), MONTH(@periode), 1);
    DECLARE @fin DATE = EOMONTH(@periode);
    DECLARE @actions TABLE (action NVARCHAR(10));

    -- saisonnalité : volume facturé moyen du mois / moyenne générale, par secteur
    SELECT s.id_secteur,
           ISNULL(CAST(m.moy_mois / NULLIF(g.moy_globale, 0) AS DECIMAL(6,3)), 1.0) AS facteur
    INTO #saison
    FROM distrib.Secteur_Reseau s
    OUTER APPLY (SELECT AVG(volume_facture_m3) AS moy_mois FROM distrib.Mesure_Secteur
                 WHERE id_secteur = s.id_secteur AND date_mesure BETWEEN @periode AND @fin) m
    OUTER APPLY (SELECT AVG(volume_facture_m3) AS moy_globale FROM distrib.Mesure_Secteur
                 WHERE id_secteur = s.id_secteur) g;

    SELECT a.id_abonne, a.type_abonne,
           CAST(CASE a.type_abonne
                    WHEN 'Domestique' THEN (3.0 + a.taille_foyer * 1.6) * (0.8 + (a.id_abonne * 7919 % 100) / 250.0)
                    WHEN 'Commercial' THEN 25 + (a.id_abonne * 7919 % 100) * 0.4
                    ELSE 80 + (a.id_abonne * 7919 % 100) * 1.2 END
                * s.facteur * (0.90 + ABS(CHECKSUM(NEWID())) % 200 / 1000.0) AS DECIMAL(8,2)) AS conso_m3,
           ABS(CHECKSUM(NEWID())) % 100 AS tirage,
           ac.type_anomalie, ABS(CHECKSUM(NEWID())) % 1000 / 1000.0 AS alea_anomalie
    INTO #src
    FROM distrib.Abonne a
    JOIN #saison s ON s.id_secteur = a.id_secteur
    LEFT JOIN distrib.Anomalie_Compteur ac ON ac.id_abonne = a.id_abonne AND ac.debut <= @periode   -- anomalie active ce mois
    WHERE a.actif = 1 AND a.date_abonnement <= @fin;

    -- Pertes « apparentes » au niveau du compteur : ce que l'abonné consomme n'est plus ce qui est facturé
    UPDATE #src
    SET conso_m3 = CAST(CASE type_anomalie
                            WHEN 'COMPTEUR_BLOQUE'      THEN conso_m3 * 0.03                 -- compteur figé
                            WHEN 'FRAUDE'               THEN conso_m3 * (0.30 + 0.10 * alea_anomalie)   -- piquage avant compteur
                            WHEN 'FUITE_APRES_COMPTEUR' THEN conso_m3 + 6 + 14 * alea_anomalie         -- fuite chez l'abonné
                        END AS DECIMAL(8,2))
    WHERE type_anomalie IS NOT NULL;

    MERGE distrib.Facture AS cible
    -- fonction table inline (ensembliste) plutôt que scalaire ligne à ligne : voir le Query Store
    USING (SELECT s.id_abonne, s.conso_m3, m.montant_dh AS montant,
                  CASE WHEN @periode >= DATEADD(MONTH, -2, CAST(GETDATE() AS DATE)) THEN 'Emise'
                       WHEN s.tirage < 7 THEN 'Impayee' ELSE 'Payee' END AS statut
           FROM #src s
           CROSS APPLY distrib.fn_MontantFactureTable(s.conso_m3, s.type_abonne) m) AS src
       ON cible.id_abonne = src.id_abonne AND cible.periode = @periode
    WHEN MATCHED THEN UPDATE SET conso_m3 = src.conso_m3, montant_dh = src.montant
    WHEN NOT MATCHED THEN INSERT (id_abonne, periode, conso_m3, montant_dh, date_emission, statut)
                          VALUES (src.id_abonne, @periode, src.conso_m3, src.montant, DATEADD(DAY, 5, @fin), src.statut)
    OUTPUT $action INTO @actions;

    IF @afficher = 1
        SELECT @periode AS periode,
               SUM(CASE WHEN action = 'INSERT' THEN 1 ELSE 0 END) AS factures_creees,
               SUM(CASE WHEN action = 'UPDATE' THEN 1 ELSE 0 END) AS factures_recalculees
        FROM @actions;
END;
GO

-- Changement de tarif tracé : la table temporelle conserve l'ancien prix automatiquement
CREATE OR ALTER PROCEDURE distrib.sp_ModifierTarif
    @id_tranche INT, @nouveau_prix DECIMAL(6,2), @motif NVARCHAR(200)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @ancien DECIMAL(6,2) = (SELECT prix_m3_dh FROM distrib.Tranche_Tarifaire WHERE id_tranche = @id_tranche);
    IF @ancien IS NULL THROW 50050, N'Tranche tarifaire introuvable.', 1;
    IF @nouveau_prix < 0 THROW 50051, N'Le prix ne peut pas être négatif.', 1;

    UPDATE distrib.Tranche_Tarifaire SET prix_m3_dh = @nouveau_prix WHERE id_tranche = @id_tranche;
    INSERT INTO audit.Journal_Operation (operation, details)
    VALUES ('CHANGEMENT_TARIF', CONCAT(N'Tranche ', @id_tranche, N' : ', @ancien, N' -> ', @nouveau_prix, N' DH/m³. Motif : ', @motif));
END;
GO

-- Impact d'une panne d'ouvrage (CTE récursive) : qui est privé d'eau ?
CREATE OR ALTER PROCEDURE distrib.sp_AnalyseImpactPanne
    @code_ouvrage VARCHAR(20)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @id INT = (SELECT id_ouvrage FROM distrib.Ouvrage WHERE code = @code_ouvrage);
    IF @id IS NULL THROW 50060, N'Ouvrage introuvable.', 1;

    SELECT i.niveau, i.code, i.nom, i.type_ouvrage, i.population_desservie,
           CASE WHEN i.alimentation_secours = 1 THEN N'Oui : autre source disponible' ELSE N'Non' END AS secours,
           i.chemin
    FROM distrib.fn_OuvragesImpactes(@id) i
    ORDER BY i.niveau, i.code;

    SELECT o.nom AS ouvrage_en_panne,
           COUNT(*) AS ouvrages_touches,
           SUM(CASE WHEN i.type_ouvrage = 'SECTEUR' THEN 1 ELSE 0 END) AS secteurs_touches,
           SUM(ISNULL(i.population_desservie, 0)) AS habitants_touches,
           SUM(CASE WHEN i.type_ouvrage IN ('PERIMETRE_IRRIGUE','ZONE_INDUSTRIELLE') THEN 1 ELSE 0 END) AS zones_eco_touchees,
           SUM(CASE WHEN i.alimentation_secours = 1 THEN 1 ELSE 0 END) AS ouvrages_avec_secours
    FROM distrib.fn_OuvragesImpactes(@id) i
    CROSS JOIN distrib.Ouvrage o
    WHERE o.id_ouvrage = @id
    GROUP BY o.nom;
END;
GO

/* =====================================================================================
   QUALITÉ (qualite)
   ===================================================================================== */
CREATE OR ALTER PROCEDURE qualite.sp_EnregistrerAnalyse
    @id_point INT, @date DATE, @ph DECIMAL(4,2), @turbidite_ntu DECIMAL(7,2), @chlore_mgl DECIMAL(5,2),
    @nitrates_mgl DECIMAL(6,2), @conductivite_uscm DECIMAL(7,1), @temperature_c DECIMAL(4,1), @coliformes_ufc INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM qualite.Point_Controle WHERE id_point = @id_point)
        THROW 50070, N'Point de contrôle introuvable.', 1;
    IF @ph NOT BETWEEN 0 AND 14 OR @turbidite_ntu < 0 OR @chlore_mgl < 0
        THROW 50071, N'Valeurs d''analyse invalides.', 1;

    MERGE qualite.Analyse AS cible
    USING (SELECT @id_point AS id_point, @date AS d) AS src
       ON cible.id_point = src.id_point AND cible.date_prelevement = src.d
    WHEN MATCHED THEN UPDATE SET ph = @ph, turbidite_ntu = @turbidite_ntu, chlore_mgl = @chlore_mgl,
                                 nitrates_mgl = @nitrates_mgl, conductivite_uscm = @conductivite_uscm,
                                 temperature_c = @temperature_c, coliformes_ufc = @coliformes_ufc
    WHEN NOT MATCHED THEN INSERT (id_point, date_prelevement, ph, turbidite_ntu, chlore_mgl, nitrates_mgl,
                                  conductivite_uscm, temperature_c, coliformes_ufc)
                          VALUES (@id_point, @date, @ph, @turbidite_ntu, @chlore_mgl, @nitrates_mgl,
                                  @conductivite_uscm, @temperature_c, @coliformes_ufc);
END;
GO

-- Résultat du laboratoire (48 h après le prélèvement) : le trigger réévalue la conformité
CREATE OR ALTER PROCEDURE qualite.sp_SaisirResultatLabo
    @id_point INT, @date DATE, @coliformes_ufc INT
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE qualite.Analyse SET coliformes_ufc = @coliformes_ufc
    WHERE id_point = @id_point AND date_prelevement = @date;
    IF @@ROWCOUNT = 0 THROW 50072, N'Aucune analyse pour ce point à cette date.', 1;
END;
GO

/* =====================================================================================
   PILOTAGE (pilotage)
   ===================================================================================== */
-- Allocation exceptionnelle d'eau. Règle de priorité : l'eau potable peut descendre jusqu'au
-- plancher urbain (5 %) ; l'irrigation et l'industrie s'arrêtent au seuil critique du barrage.
CREATE OR ALTER PROCEDURE pilotage.sp_AllouerEau
    @id_barrage INT, @id_zone INT, @volume_m3 DECIMAL(14,2), @date DATE, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @tc INT = @@TRANCOUNT;
    DECLARE @volume_mm3 DECIMAL(14,4), @capacite DECIMAL(10,2), @seuil_critique DECIMAL(5,2), @type_zone VARCHAR(20),
            @plancher_mm3 DECIMAL(14,4), @nom_barrage NVARCHAR(100), @nom_zone NVARCHAR(100), @msg NVARCHAR(400);

    BEGIN TRY
        IF @volume_m3 <= 0
            THROW 50040, N'Le volume demandé doit être positif.', 1;
        IF NOT EXISTS (SELECT 1 FROM distrib.Barrage_Zone WHERE id_barrage = @id_barrage AND id_zone = @id_zone)
            THROW 50041, N'Ce barrage ne dessert pas cette zone.', 1;

        SELECT @type_zone = type_zone, @nom_zone = nom FROM distrib.Zone_Consommation WHERE id_zone = @id_zone;

        IF @tc = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION sp_AllouerEau;

        SELECT @volume_mm3 = volume_actuel_mm3, @capacite = capacite_mm3, @seuil_critique = seuil_critique_pct, @nom_barrage = nom
        FROM hydro.Barrage WITH (UPDLOCK, HOLDLOCK) WHERE id_barrage = @id_barrage;

        SET @plancher_mm3 = @capacite * CASE WHEN @type_zone = 'Urbaine' THEN ref.fn_Param('PLANCHER_URBAIN_PCT')
                                             ELSE @seuil_critique END / 100.0;
        IF @volume_mm3 - @volume_m3 / 1000000.0 < @plancher_mm3
        BEGIN
            SET @msg = CONCAT(N'Allocation refusée : ', @nom_barrage, N' passerait sous son plancher de ',
                              CAST(@plancher_mm3 AS DECIMAL(10,2)), N' Mm³ (zone ', @type_zone, N').');
            THROW 50042, @msg, 1;
        END;

        UPDATE hydro.Barrage SET volume_actuel_mm3 = volume_actuel_mm3 - @volume_m3 / 1000000.0 WHERE id_barrage = @id_barrage;
        INSERT INTO pilotage.Allocation_Eau (id_barrage, id_zone, date_allocation, volume_m3) VALUES (@id_barrage, @id_zone, @date, @volume_m3);
        INSERT INTO audit.Journal_Operation (operation, details)
        VALUES ('ALLOCATION', CONCAT(FORMAT(@volume_m3, 'N0', 'fr-FR'), N' m³ de ', @nom_barrage, N' vers ', @nom_zone));

        IF @tc = 0 COMMIT TRANSACTION;

        IF @afficher = 1
            SELECT N'Allocation acceptée' AS resultat, @nom_barrage AS barrage, @nom_zone AS zone,
                   @volume_m3 AS volume_m3, hydro.fn_TauxRemplissage(@id_barrage) AS taux_apres_pct;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() = -1 OR (XACT_STATE() = 1 AND @tc = 0) ROLLBACK TRANSACTION;
        ELSE IF XACT_STATE() = 1 ROLLBACK TRANSACTION sp_AllouerEau;
        -- écrit APRÈS le rollback : la trace du refus est conservée
        INSERT INTO audit.Journal_Operation (operation, details) VALUES ('ALLOCATION_REFUSEE', LEFT(ERROR_MESSAGE(), 500));
        THROW;
    END CATCH;
END;
GO

-- Détection automatique : sécheresse (CURSEUR régions), autonomie (CURSEUR barrages),
-- nappes surexploitées et rendement de réseau faible (ensembliste)
CREATE OR ALTER PROCEDURE pilotage.sp_GenererAlertes
    @date DATE, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @id_region INT, @nom_region NVARCHAR(100), @indice DECIMAL(6,2),
            @id_barrage INT, @nom_barrage NVARCHAR(100), @jours INT,
            @sech_mod DECIMAL(6,2) = ref.fn_Param('SECHERESSE_MODEREE_PCT'),
            @sech_sev DECIMAL(6,2) = ref.fn_Param('SECHERESSE_SEVERE_PCT'),
            @auto_al INT = ref.fn_Param('AUTONOMIE_ALERTE_JOURS'),
            @auto_cr INT = ref.fn_Param('AUTONOMIE_CRITIQUE_JOURS');

    /* a) Sécheresse : parcours des régions */
    DECLARE cur_regions CURSOR LOCAL FAST_FORWARD FOR SELECT id_region, nom FROM ref.Region;
    OPEN cur_regions;
    FETCH NEXT FROM cur_regions INTO @id_region, @nom_region;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @indice = hydro.fn_IndiceSecheresse(@id_region, @date);
        IF @indice IS NOT NULL AND @indice < @sech_mod
           AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte WHERE id_region = @id_region AND categorie = 'SECHERESSE' AND date_concernee = @date)
            INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, message)
            VALUES (@date, 'SECHERESSE', CASE WHEN @indice < @sech_sev THEN 'Critique' ELSE 'Attention' END, @id_region,
                    CONCAT(N'Région ', @nom_region, N' : pluie des 30 derniers jours = ', @indice, N' % de la normale.'));
        FETCH NEXT FROM cur_regions INTO @id_region, @nom_region;
    END;
    CLOSE cur_regions;
    DEALLOCATE cur_regions;

    /* b) Autonomie des barrages */
    DECLARE cur_barrages CURSOR LOCAL FAST_FORWARD FOR SELECT id_barrage, nom FROM hydro.Barrage;
    OPEN cur_barrages;
    FETCH NEXT FROM cur_barrages INTO @id_barrage, @nom_barrage;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @jours = hydro.fn_JoursAutonomie(@id_barrage);
        IF @jours IS NOT NULL AND @jours < @auto_al
           AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte WHERE id_barrage = @id_barrage AND categorie = 'AUTONOMIE_FAIBLE' AND date_concernee = @date)
            INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_barrage, message)
            SELECT @date, 'AUTONOMIE_FAIBLE', CASE WHEN @jours < @auto_cr THEN 'Critique' ELSE 'Attention' END, id_region, id_barrage,
                   CONCAT(N'Barrage ', @nom_barrage, N' : environ ', @jours, N' jours d''eau sans nouvelles pluies.')
            FROM hydro.Barrage WHERE id_barrage = @id_barrage;
        FETCH NEXT FROM cur_barrages INTO @id_barrage, @nom_barrage;
    END;
    CLOSE cur_barrages;
    DEALLOCATE cur_barrages;

    /* c) Nappes : baisse annuelle supérieure au seuil (régression linéaire sur 365 jours) */
    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_nappe, message)
    SELECT @date, 'NAPPE_SUREXPLOITEE', 'Attention', n.id_region, n.id_nappe,
           CONCAT(n.nom, N' : le niveau baisse de ', t.tendance, N' m/an (seuil ', ref.fn_Param('NAPPE_BAISSE_ALERTE_M_AN'), N' m/an).')
    FROM hydro.Nappe n
    CROSS APPLY (SELECT hydro.fn_TendanceNappe(n.id_nappe, @date, 365) AS tendance) t
    WHERE t.tendance >= ref.fn_Param('NAPPE_BAISSE_ALERTE_M_AN')
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a WHERE a.id_nappe = n.id_nappe
                      AND a.categorie = 'NAPPE_SUREXPLOITEE' AND a.traitee = 0);

    /* d) Réseau : rendement des 7 derniers jours sous le seuil critique */
    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_zone, id_secteur, message)
    SELECT @date, 'RENDEMENT_FAIBLE', 'Attention', z.id_region, z.id_zone, s.id_secteur,
           CONCAT(N'Secteur ', s.code, N' : rendement de ', r.rendement, N' % sur 7 jours (seuil ',
                  ref.fn_Param('RENDEMENT_CRITIQUE_PCT'), N' %). Campagne de recherche de fuites recommandée.')
    FROM distrib.Secteur_Reseau s
    JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
    CROSS APPLY (SELECT distrib.fn_RendementReseau(s.id_secteur, DATEADD(DAY, -6, @date), @date) AS rendement) r
    WHERE r.rendement < ref.fn_Param('RENDEMENT_CRITIQUE_PCT')
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a WHERE a.id_secteur = s.id_secteur
                      AND a.categorie = 'RENDEMENT_FAIBLE' AND a.traitee = 0);

    IF @afficher = 1
        SELECT TOP (25) id_alerte, date_concernee, categorie, niveau, region, barrage, zone, secteur, nappe, message
        FROM pilotage.vw_AlertesActives
        ORDER BY CASE niveau WHEN 'Critique' THEN 1 WHEN 'Attention' THEN 2 ELSE 3 END, date_concernee DESC;
END;
GO

-- Rationnement automatique selon l'état des barrages (TRANSACTION + OUTPUT ; historisé par la table temporelle)
--   CRITIQUE : agriculture 50 %, industrie 80 %, eau potable 90 %
--   ALERTE   : agriculture 70 %, industrie 90 %, eau potable 100 %
CREATE OR ALTER PROCEDURE pilotage.sp_PlanRationnement
    @id_region INT, @date DATE, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @tc INT = @@TRANCOUNT;
    DECLARE @changements TABLE (id_zone INT, ancien_coef DECIMAL(3,2), nouveau_coef DECIMAL(3,2));

    BEGIN TRY
        IF @tc = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION sp_Rationnement;

        WITH etat_zone AS (
            SELECT bz.id_zone,
                   MAX(CASE hydro.fn_EtatBarrage(bz.id_barrage) WHEN 'CRITIQUE' THEN 2 WHEN 'ALERTE' THEN 1 ELSE 0 END) AS gravite
            FROM distrib.Barrage_Zone bz
            JOIN distrib.Zone_Consommation z ON z.id_zone = bz.id_zone
            WHERE z.id_region = @id_region
            GROUP BY bz.id_zone)
        UPDATE z
        SET z.coef_restriction =
            CASE e.gravite
                WHEN 2 THEN CASE z.type_zone WHEN 'Agricole' THEN 0.50 WHEN 'Industrielle' THEN 0.80 ELSE 0.90 END
                WHEN 1 THEN CASE z.type_zone WHEN 'Agricole' THEN 0.70 WHEN 'Industrielle' THEN 0.90 ELSE 1.00 END
                ELSE 1.00 END
        OUTPUT inserted.id_zone, deleted.coef_restriction, inserted.coef_restriction INTO @changements
        FROM distrib.Zone_Consommation z
        JOIN etat_zone e ON e.id_zone = z.id_zone
        WHERE z.coef_restriction <>
              CASE e.gravite
                  WHEN 2 THEN CASE z.type_zone WHEN 'Agricole' THEN 0.50 WHEN 'Industrielle' THEN 0.80 ELSE 0.90 END
                  WHEN 1 THEN CASE z.type_zone WHEN 'Agricole' THEN 0.70 WHEN 'Industrielle' THEN 0.90 ELSE 1.00 END
                  ELSE 1.00 END;

        INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_zone, message)
        SELECT @date, 'RATIONNEMENT', 'Info', z.id_region, z.id_zone,
               CONCAT(N'Zone ', z.nom, N' : quota passé de ', CAST(c.ancien_coef * 100 AS INT), N' % à ',
                      CAST(c.nouveau_coef * 100 AS INT), N' % du besoin de référence.')
        FROM @changements c JOIN distrib.Zone_Consommation z ON z.id_zone = c.id_zone;

        IF EXISTS (SELECT 1 FROM @changements)
            INSERT INTO audit.Journal_Operation (operation, details)
            SELECT 'RATIONNEMENT', CONCAT(COUNT(*), N' zone(s) modifiée(s) dans la région ', @id_region) FROM @changements;

        IF @tc = 0 COMMIT TRANSACTION;

        IF @afficher = 1
            SELECT z.nom AS zone, z.type_zone, c.ancien_coef, c.nouveau_coef,
                   CAST(z.besoin_ref_m3_jour * (c.ancien_coef - c.nouveau_coef) AS DECIMAL(14,0)) AS eau_economisee_m3_jour
            FROM @changements c JOIN distrib.Zone_Consommation z ON z.id_zone = c.id_zone;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() = -1 OR (XACT_STATE() = 1 AND @tc = 0) ROLLBACK TRANSACTION;
        ELSE IF XACT_STATE() = 1 ROLLBACK TRANSACTION sp_Rationnement;
        EXEC audit.sp_LogErreur @contexte = N'pilotage.sp_PlanRationnement';
        THROW;
    END CATCH;
END;
GO

-- L'EAU DE MER : volume à dessaler pour une date (paramètres OUTPUT)
--   besoin prévu (réseau de neurones, sinon moyenne 7 jours)
--   - barrages (réduits si ALERTE / CRITIQUE) - nappes (réduites si surexploitées)
--   = déficit couvert par le dessalement, dans la limite de la capacité des stations
-- @source_prevision : 'CONSOMMATION' (MLP, J+1) ou 'CONSO_7J' (Transformer probabiliste, J+1 à J+7)
-- @quantile         : 'Q50' (médiane) ou 'Q90' (prudent : couvre 9 jours sur 10)
CREATE OR ALTER PROCEDURE pilotage.sp_PlanifierDessalement
    @id_region INT, @date_cible DATE,
    @volume_recommande_m3 DECIMAL(14,2) OUTPUT, @cout_estime_dh DECIMAL(16,2) OUTPUT,
    @afficher BIT = 1, @source_prevision VARCHAR(20) = 'CONSOMMATION', @quantile CHAR(3) = 'Q50'
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @tc INT = @@TRANCOUNT;
    DECLARE @besoins TABLE (id_zone INT PRIMARY KEY, besoin_m3 DECIMAL(14,2), source_besoin VARCHAR(20));
    DECLARE @besoin_total DECIMAL(14,2), @dispo_barrages DECIMAL(14,2), @dispo_nappes DECIMAL(14,2),
            @capacite_totale DECIMAL(14,2), @deficit DECIMAL(14,2);

    INSERT INTO @besoins
    SELECT z.id_zone,
           COALESCE(p.valeur, distrib.fn_ConsommationMoyenne(z.id_zone, DATEADD(DAY, -1, @date_cible), 7)),
           CASE WHEN p.valeur IS NULL THEN 'MOYENNE_7_JOURS' ELSE 'RESEAU_NEURONES' END
    FROM distrib.Zone_Consommation z
    OUTER APPLY (SELECT TOP (1) CASE WHEN @quantile = 'Q90' THEN COALESCE(pr.borne_haute, pr.valeur) ELSE pr.valeur END AS valeur
                 FROM ia.Prevision pr
                 WHERE pr.type_prevision = @source_prevision AND pr.id_objet = z.id_zone AND pr.date_cible = @date_cible
                 ORDER BY pr.date_generation DESC) p
    WHERE z.id_region = @id_region;

    SELECT @besoin_total = ISNULL(SUM(besoin_m3), 0) FROM @besoins;

    SELECT @dispo_barrages = ISNULL(SUM(b.besoin_m3 * bz.part_pct / 100.0 *
               CASE hydro.fn_EtatBarrage(bz.id_barrage) WHEN 'CRITIQUE' THEN 0.5 WHEN 'ALERTE' THEN 0.8 ELSE 1.0 END), 0)
    FROM @besoins b JOIN distrib.Barrage_Zone bz ON bz.id_zone = b.id_zone;

    SELECT @dispo_nappes = ISNULL(SUM(b.besoin_m3 * nz.part_pct / 100.0 *
               CASE WHEN hydro.fn_TendanceNappe(nz.id_nappe, DATEADD(DAY, -1, @date_cible), 365)
                         >= ref.fn_Param('NAPPE_BAISSE_ALERTE_M_AN') THEN 0.7 ELSE 1.0 END), 0)
    FROM @besoins b JOIN distrib.Nappe_Zone nz ON nz.id_zone = b.id_zone;

    SELECT @capacite_totale = ISNULL(SUM(capacite_m3_jour), 0) FROM mer.Station_Dessalement WHERE id_region = @id_region;

    SET @deficit = @besoin_total - @dispo_barrages - @dispo_nappes;
    SET @volume_recommande_m3 = CASE WHEN @deficit <= 0 THEN 0 WHEN @deficit > @capacite_totale THEN @capacite_totale ELSE @deficit END;

    BEGIN TRY
        IF @tc = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION sp_Dessalement;
        DELETE pd FROM mer.Production_Dessalement pd
        JOIN mer.Station_Dessalement sd ON sd.id_station_dess = pd.id_station_dess
        WHERE sd.id_region = @id_region AND pd.date_prod = @date_cible AND pd.statut = 'Planifiee';

        IF @volume_recommande_m3 > 0
            INSERT INTO mer.Production_Dessalement (id_station_dess, date_prod, volume_m3, statut)
            SELECT id_station_dess, @date_cible, CAST(@volume_recommande_m3 * capacite_m3_jour / @capacite_totale AS DECIMAL(12,2)), 'Planifiee'
            FROM mer.Station_Dessalement WHERE id_region = @id_region;
        IF @tc = 0 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() = -1 OR (XACT_STATE() = 1 AND @tc = 0) ROLLBACK TRANSACTION;
        ELSE IF XACT_STATE() = 1 ROLLBACK TRANSACTION sp_Dessalement;
        EXEC audit.sp_LogErreur @contexte = N'pilotage.sp_PlanifierDessalement';
        THROW;
    END CATCH;

    SELECT @cout_estime_dh = ISNULL(SUM(pd.volume_m3 * sd.cout_m3_dh), 0)
    FROM mer.Production_Dessalement pd JOIN mer.Station_Dessalement sd ON sd.id_station_dess = pd.id_station_dess
    WHERE sd.id_region = @id_region AND pd.date_prod = @date_cible AND pd.statut = 'Planifiee';

    IF @afficher = 1
        SELECT r.nom AS region, @date_cible AS date_cible, @besoin_total AS besoin_prevu_m3,
               (SELECT MAX(source_besoin) FROM @besoins) AS source_prevision,
               CAST(@dispo_barrages AS DECIMAL(14,0)) AS fourni_barrages_m3,
               CAST(@dispo_nappes AS DECIMAL(14,0))   AS fourni_nappes_m3,
               @deficit AS deficit_m3, @capacite_totale AS capacite_dessalement_m3,
               @volume_recommande_m3 AS dessalement_planifie_m3,
               CASE WHEN @deficit > @capacite_totale THEN @deficit - @capacite_totale ELSE 0 END AS deficit_restant_m3,
               @cout_estime_dh AS cout_estime_dh,
               CASE WHEN @deficit <= 0 THEN N'Pas de dessalement supplémentaire nécessaire'
                    WHEN @deficit <= @capacite_totale THEN N'Déficit couvert par le dessalement'
                    ELSE N'Capacité insuffisante : rationnement + transfert d''eau' END AS decision
        FROM ref.Region r WHERE r.id_region = @id_region;
END;
GO

-- Interventions terrain
CREATE OR ALTER PROCEDURE pilotage.sp_OuvrirIntervention
    @type VARCHAR(12), @priorite TINYINT, @id_region INT, @description NVARCHAR(400),
    @id_secteur INT = NULL, @id_point INT = NULL, @id_alerte BIGINT = NULL, @volume_perdu_m3 DECIMAL(12,2) = NULL,
    @id_intervention BIGINT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO pilotage.Intervention (type_intervention, priorite, id_region, id_secteur, id_point, id_alerte, description, volume_perdu_estime_m3)
    VALUES (@type, @priorite, @id_region, @id_secteur, @id_point, @id_alerte, @description, @volume_perdu_m3);
    SET @id_intervention = SCOPE_IDENTITY();
END;
GO

CREATE OR ALTER PROCEDURE pilotage.sp_ChangerStatutIntervention
    @id_intervention BIGINT, @statut VARCHAR(10), @rapport NVARCHAR(400) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM pilotage.Intervention WHERE id_intervention = @id_intervention)
        THROW 50081, N'Intervention introuvable.', 1;
    UPDATE pilotage.Intervention
    SET statut = @statut,
        date_cloture = CASE WHEN @statut = 'Cloturee' THEN SYSDATETIME() END,
        rapport_cloture = COALESCE(@rapport, rapport_cloture)
    WHERE id_intervention = @id_intervention;
END;
GO

-- Indicateurs clés du jour (national + par région), écrits par MERGE dans KPI_Journalier
CREATE OR ALTER PROCEDURE pilotage.sp_CalculerKPI
    @date DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @k TABLE (code_kpi VARCHAR(40), perimetre VARCHAR(10), valeur DECIMAL(18,4), unite NVARCHAR(20));

    -- remplissage des barrages à la date (dernière mesure <= date)
    WITH vol AS (
        SELECT b.id_region, b.capacite_mm3, m.volume_mm3
        FROM hydro.Barrage b
        CROSS APPLY (SELECT TOP (1) volume_mm3 FROM hydro.Mesure_Barrage
                     WHERE id_barrage = b.id_barrage AND date_mesure <= @date ORDER BY date_mesure DESC) m)
    INSERT INTO @k
    SELECT 'TAUX_REMPLISSAGE', COALESCE(r.code, 'NATIONAL'), SUM(v.volume_mm3) * 100.0 / SUM(v.capacite_mm3), N'%'
    FROM vol v LEFT JOIN ref.Region r ON r.id_region = v.id_region
    GROUP BY GROUPING SETS ((r.code), ())                         -- GROUPING SETS : régions + total national
    UNION ALL
    SELECT 'RESERVE_BARRAGES', COALESCE(r.code, 'NATIONAL'), SUM(v.volume_mm3), N'Mm³'
    FROM vol v LEFT JOIN ref.Region r ON r.id_region = v.id_region
    GROUP BY GROUPING SETS ((r.code), ());

    INSERT INTO @k
    SELECT 'CONSOMMATION', COALESCE(r.code, 'NATIONAL'), SUM(c.volume_m3), N'm³'
    FROM distrib.Consommation_Quotidienne c
    JOIN distrib.Zone_Consommation z ON z.id_zone = c.id_zone
    JOIN ref.Region r ON r.id_region = z.id_region
    WHERE c.date_conso = @date
    GROUP BY GROUPING SETS ((r.code), ());

    INSERT INTO @k
    SELECT 'DESSALEMENT', COALESCE(r.code, 'NATIONAL'), SUM(p.volume_m3), N'm³'
    FROM mer.Production_Dessalement p
    JOIN mer.Station_Dessalement s ON s.id_station_dess = p.id_station_dess
    JOIN ref.Region r ON r.id_region = s.id_region
    WHERE p.date_prod = @date AND p.statut = 'Realisee'
    GROUP BY GROUPING SETS ((r.code), ());

    INSERT INTO @k
    SELECT 'RENDEMENT_RESEAU_7J', COALESCE(r.code, 'NATIONAL'), SUM(m.volume_facture_m3) * 100.0 / NULLIF(SUM(m.volume_injecte_m3), 0), N'%'
    FROM distrib.Mesure_Secteur m
    JOIN distrib.Secteur_Reseau s ON s.id_secteur = m.id_secteur
    JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
    JOIN ref.Region r ON r.id_region = z.id_region
    WHERE m.date_mesure BETWEEN DATEADD(DAY, -6, @date) AND @date
    GROUP BY GROUPING SETS ((r.code), ());

    INSERT INTO @k
    SELECT 'CONFORMITE_QUALITE_30J', COALESCE(r.code, 'NATIONAL'),
           SUM(CASE WHEN a.statut = 'CONFORME' THEN 1.0 ELSE 0 END) * 100 / NULLIF(SUM(CASE WHEN a.statut <> 'EN_ATTENTE_LABO' THEN 1 ELSE 0 END), 0), N'%'
    FROM qualite.Analyse a
    JOIN qualite.Point_Controle p ON p.id_point = a.id_point
    JOIN ref.Region r ON r.id_region = p.id_region
    WHERE a.date_prelevement BETWEEN DATEADD(DAY, -29, @date) AND @date
    GROUP BY GROUPING SETS ((r.code), ());

    INSERT INTO @k
    SELECT 'INDICE_SECHERESSE', r.code, hydro.fn_IndiceSecheresse(r.id_region, @date), N'% normale' FROM ref.Region r
    UNION ALL
    SELECT 'ALERTES_CRITIQUES', 'NATIONAL', COUNT(*), N'nb' FROM pilotage.Alerte WHERE traitee = 0 AND niveau = 'Critique';

    MERGE pilotage.KPI_Journalier AS cible
    USING @k AS src ON cible.date_kpi = @date AND cible.code_kpi = src.code_kpi AND cible.perimetre = src.perimetre
    WHEN MATCHED THEN UPDATE SET valeur = src.valeur, unite = src.unite
    WHEN NOT MATCHED THEN INSERT (date_kpi, code_kpi, perimetre, valeur, unite) VALUES (@date, src.code_kpi, src.perimetre, src.valeur, src.unite);
END;
GO

-- Rapport mensuel complet (plusieurs jeux de résultats : fenêtres, RANK, PIVOT)
CREATE OR ALTER PROCEDURE pilotage.sp_RapportMensuel
    @annee INT, @mois INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @debut DATE = DATEFROMPARTS(@annee, @mois, 1);
    DECLARE @fin DATE = EOMONTH(@debut);

    -- 1) Pluie du mois vs normale
    SELECT r.nom AS region, p.pluie_mm AS pluie_mois_mm, n.pluie_normale_mm,
           CAST(p.pluie_mm * 100.0 / NULLIF(n.pluie_normale_mm, 0) AS DECIMAL(6,1)) AS pct_normale
    FROM ref.Region r
    JOIN ref.Normale_Pluie n ON n.id_region = r.id_region AND n.mois = @mois
    CROSS APPLY (SELECT hydro.fn_PluieCumulee(r.id_region, @debut, @fin) AS pluie_mm) p;

    -- 2) Barrages : volume début / fin (FIRST_VALUE / LAST_VALUE), apports, lâchers
    WITH m AS (
        SELECT mb.id_barrage, mb.apport_mm3, mb.lacher_mm3, mb.evaporation_mm3,
               FIRST_VALUE(mb.volume_mm3) OVER (PARTITION BY mb.id_barrage ORDER BY mb.date_mesure
                                                ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) AS vol_debut,
               LAST_VALUE(mb.volume_mm3)  OVER (PARTITION BY mb.id_barrage ORDER BY mb.date_mesure
                                                ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) AS vol_fin
        FROM hydro.Mesure_Barrage mb WHERE mb.date_mesure BETWEEN @debut AND @fin)
    SELECT b.nom AS barrage,
           CAST(MIN(m.vol_debut) AS DECIMAL(10,2)) AS volume_debut_mm3, CAST(MIN(m.vol_fin) AS DECIMAL(10,2)) AS volume_fin_mm3,
           CAST(MIN(m.vol_fin) - MIN(m.vol_debut) AS DECIMAL(10,2)) AS variation_mm3,
           CAST(SUM(m.apport_mm3) AS DECIMAL(10,2)) AS apports_mm3, CAST(SUM(m.lacher_mm3) AS DECIMAL(10,2)) AS lachers_mm3,
           CAST(SUM(m.evaporation_mm3) AS DECIMAL(10,2)) AS evaporation_mm3,
           CAST(MIN(m.vol_fin) * 100.0 / b.capacite_mm3 AS DECIMAL(5,2)) AS taux_fin_pct
    FROM m JOIN hydro.Barrage b ON b.id_barrage = m.id_barrage
    GROUP BY b.nom, b.capacite_mm3;

    -- 3) Consommation par zone + classement (lecture de la VUE INDEXÉE)
    SELECT z.nom AS zone, z.type_zone, v.total_m3,
           CAST(v.total_m3 / v.nb_jours AS DECIMAL(14,0)) AS moyenne_jour_m3,
           CAST(v.total_m3 / v.nb_jours * 1000.0 / NULLIF(z.population, 0) AS DECIMAL(8,1)) AS litres_hab_jour,
           RANK() OVER (ORDER BY v.total_m3 DESC) AS rang
    FROM distrib.vw_ConsoMensuelle v WITH (NOEXPAND)
    JOIN distrib.Zone_Consommation z ON z.id_zone = v.id_zone
    WHERE v.annee = @annee AND v.mois = @mois;

    -- 4) Eau de mer : production, énergie, coût
    SELECT sd.nom AS station, SUM(pd.volume_m3) AS production_m3,
           SUM(pd.volume_m3 * sd.energie_kwh_m3) AS energie_kwh, SUM(pd.volume_m3 * sd.cout_m3_dh) AS cout_dh,
           CAST(SUM(pd.volume_m3) * 100.0 / (sd.capacite_m3_jour * DAY(@fin)) AS DECIMAL(5,1)) AS taux_utilisation_pct
    FROM mer.Production_Dessalement pd JOIN mer.Station_Dessalement sd ON sd.id_station_dess = pd.id_station_dess
    WHERE pd.statut = 'Realisee' AND pd.date_prod BETWEEN @debut AND @fin
    GROUP BY sd.nom, sd.capacite_m3_jour;

    -- 5) Réseau : rendement par secteur et classement des pires secteurs
    SELECT s.code AS secteur, CAST(SUM(m.volume_facture_m3) * 100.0 / SUM(m.volume_injecte_m3) AS DECIMAL(5,2)) AS rendement_pct,
           CAST(SUM(m.volume_injecte_m3 - m.volume_facture_m3) AS DECIMAL(14,0)) AS eau_non_facturee_m3,
           DENSE_RANK() OVER (ORDER BY SUM(m.volume_facture_m3) * 1.0 / SUM(m.volume_injecte_m3)) AS rang_priorite_fuites
    FROM distrib.Mesure_Secteur m JOIN distrib.Secteur_Reseau s ON s.id_secteur = m.id_secteur
    WHERE m.date_mesure BETWEEN @debut AND @fin
    GROUP BY s.code;

    -- 6) Qualité : taux de conformité par type de point
    SELECT p.type_point, COUNT(*) AS analyses,
           CAST(SUM(CASE WHEN a.statut = 'CONFORME' THEN 1.0 ELSE 0 END) * 100
                / NULLIF(SUM(CASE WHEN a.statut <> 'EN_ATTENTE_LABO' THEN 1 ELSE 0 END), 0) AS DECIMAL(5,1)) AS conformite_pct
    FROM qualite.Analyse a JOIN qualite.Point_Controle p ON p.id_point = a.id_point
    WHERE a.date_prelevement BETWEEN @debut AND @fin
    GROUP BY p.type_point;

    -- 7) Facturation : chiffre d'affaires et impayés
    SELECT type_abonne, SUM(nb_factures) AS factures, SUM(volume_m3) AS volume_m3,
           SUM(chiffre_affaires_dh) AS chiffre_affaires_dh, SUM(impayes_dh) AS impayes_dh
    FROM distrib.vw_FacturationMensuelle WHERE periode = @debut
    GROUP BY type_abonne;

    -- 8) Alertes du mois par catégorie et niveau (PIVOT)
    SELECT categorie, [Info], [Attention], [Critique]
    FROM (SELECT categorie, niveau, id_alerte FROM pilotage.Alerte WHERE date_concernee BETWEEN @debut AND @fin) src
    PIVOT (COUNT(id_alerte) FOR niveau IN ([Info], [Attention], [Critique])) pvt
    ORDER BY categorie;
END;
GO

-- Données du tableau de bord au format JSON (consommées par l'application web)
CREATE OR ALTER PROCEDURE pilotage.sp_TableauBord_JSON
AS
BEGIN
    SET NOCOUNT ON;
    SELECT
        JSON_QUERY((SELECT * FROM pilotage.vw_TableauBordNational FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)) AS [national],
        JSON_QUERY((SELECT barrage, region, taux_pct, etat, jours_autonomie_sans_pluie FROM hydro.vw_EtatBarrages FOR JSON PATH)) AS barrages,
        JSON_QUERY((SELECT TOP (10) categorie, niveau, region, message FROM pilotage.vw_AlertesActives
                    ORDER BY CASE niveau WHEN 'Critique' THEN 1 WHEN 'Attention' THEN 2 ELSE 3 END, date_concernee DESC
                    FOR JSON PATH)) AS alertes
    FOR JSON PATH, WITHOUT_ARRAY_WRAPPER;
END;
GO

/* =====================================================================================
   QUALITÉ DES DONNÉES ET DOCUMENTATION
   ===================================================================================== */
-- Contrôle des données : jours manquants ("gaps and islands") + valeurs aberrantes (z-score)
CREATE OR ALTER PROCEDURE audit.sp_ControleQualiteDonnees
    @date_fin DATE, @nb_jours INT = 90, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @debut DATE = DATEADD(DAY, -@nb_jours + 1, @date_fin);

    -- a) Trous dans les séries : écart > 1 jour entre deux relevés consécutifs (LEAD)
    WITH series AS (
        SELECT N'Station météo' AS source, s.nom AS objet, p.date_mesure AS d,
               LEAD(p.date_mesure) OVER (PARTITION BY p.id_station ORDER BY p.date_mesure) AS d_suivante
        FROM hydro.Pluviometrie p JOIN hydro.Station_Meteo s ON s.id_station = p.id_station
        WHERE p.date_mesure BETWEEN @debut AND @date_fin
        UNION ALL
        SELECT N'Barrage', b.nom, m.date_mesure, LEAD(m.date_mesure) OVER (PARTITION BY m.id_barrage ORDER BY m.date_mesure)
        FROM hydro.Mesure_Barrage m JOIN hydro.Barrage b ON b.id_barrage = m.id_barrage
        WHERE m.date_mesure BETWEEN @debut AND @date_fin
        UNION ALL
        SELECT N'Zone', z.nom, c.date_conso, LEAD(c.date_conso) OVER (PARTITION BY c.id_zone ORDER BY c.date_conso)
        FROM distrib.Consommation_Quotidienne c JOIN distrib.Zone_Consommation z ON z.id_zone = c.id_zone
        WHERE c.date_conso BETWEEN @debut AND @date_fin)
    SELECT source, objet, DATEADD(DAY, 1, d) AS trou_debut, DATEADD(DAY, -1, d_suivante) AS trou_fin,
           DATEDIFF(DAY, d, d_suivante) - 1 AS jours_manquants
    INTO #trous
    FROM series
    WHERE DATEDIFF(DAY, d, d_suivante) > 1;

    -- b) Valeurs aberrantes de consommation : |z| > 4 par rapport aux 30 jours précédents
    WITH stats AS (
        SELECT c.id_zone, c.date_conso, c.volume_m3,
               AVG(c.volume_m3)   OVER (PARTITION BY c.id_zone ORDER BY c.date_conso ROWS BETWEEN 30 PRECEDING AND 1 PRECEDING) AS moy,
               STDEV(c.volume_m3) OVER (PARTITION BY c.id_zone ORDER BY c.date_conso ROWS BETWEEN 30 PRECEDING AND 1 PRECEDING) AS ecart
        FROM distrib.Consommation_Quotidienne c
        WHERE c.date_conso BETWEEN DATEADD(DAY, -31, @debut) AND @date_fin)
    SELECT z.nom AS zone, s.date_conso, s.volume_m3, CAST(s.moy AS DECIMAL(14,0)) AS moyenne_30j,
           CAST((s.volume_m3 - s.moy) / NULLIF(s.ecart, 0) AS DECIMAL(8,2)) AS z_score
    INTO #aberrants
    FROM stats s JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
    WHERE s.date_conso >= @debut AND ABS((s.volume_m3 - s.moy) / NULLIF(s.ecart, 0)) > 4;

    -- c) Une série qui s'arrête avant la date de fin = capteur muet
    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, message)
    SELECT @date_fin, 'DONNEES_MANQUANTES', 'Attention',
           CONCAT(N'Station météo ', s.nom, N' : aucun relevé depuis le ', FORMAT(MAX(p.date_mesure), 'dd/MM/yyyy'), N'.')
    FROM hydro.Station_Meteo s
    LEFT JOIN hydro.Pluviometrie p ON p.id_station = s.id_station
    GROUP BY s.id_station, s.nom
    HAVING MAX(p.date_mesure) < DATEADD(DAY, -2, @date_fin)
       AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a WHERE a.categorie = 'DONNEES_MANQUANTES' AND a.traitee = 0
                       AND a.message LIKE CONCAT(N'%', s.nom, N'%'));

    IF @afficher = 1
    BEGIN
        SELECT * FROM #trous ORDER BY source, objet, trou_debut;
        SELECT * FROM #aberrants ORDER BY ABS(z_score) DESC;
    END;
END;
GO

-- Dictionnaire de données généré depuis le catalogue système (sert aussi à produire la documentation)
CREATE OR ALTER PROCEDURE audit.sp_DictionnaireDonnees
AS
BEGIN
    SET NOCOUNT ON;
    SELECT s.name AS schema_nom, t.name AS table_nom, c.column_id AS ordre, c.name AS colonne,
           CASE WHEN ty.name IN ('decimal','numeric') THEN CONCAT(ty.name, '(', c.precision, ',', c.scale, ')')
                WHEN ty.name IN ('varchar','char','varbinary') THEN CONCAT(ty.name, '(', IIF(c.max_length = -1, 'MAX', CAST(c.max_length AS VARCHAR(10))), ')')
                WHEN ty.name IN ('nvarchar','nchar') THEN CONCAT(ty.name, '(', IIF(c.max_length = -1, 'MAX', CAST(c.max_length / 2 AS VARCHAR(10))), ')')
                ELSE ty.name END AS type_donnee,
           c.is_nullable AS nullable,
           CAST(CASE WHEN pk.column_id IS NOT NULL THEN 1 ELSE 0 END AS BIT) AS cle_primaire,
           fk.reference AS cle_etrangere_vers,
           CAST(c.is_identity AS BIT) AS identite,
           CAST(c.is_computed AS BIT) AS calculee,
           CAST(CASE WHEN mc.column_id IS NOT NULL THEN 1 ELSE 0 END AS BIT) AS masquee,
           t.temporal_type_desc AS type_temporel
    FROM sys.tables t
    JOIN sys.schemas s ON s.schema_id = t.schema_id
    JOIN sys.columns c ON c.object_id = t.object_id
    JOIN sys.types ty ON ty.user_type_id = c.user_type_id
    LEFT JOIN (SELECT ic.object_id, ic.column_id FROM sys.indexes i
               JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
               WHERE i.is_primary_key = 1) pk ON pk.object_id = c.object_id AND pk.column_id = c.column_id
    OUTER APPLY (SELECT TOP (1) CONCAT(SCHEMA_NAME(rt.schema_id), '.', rt.name, '.', rc.name) AS reference
                 FROM sys.foreign_key_columns fkc
                 JOIN sys.tables rt ON rt.object_id = fkc.referenced_object_id
                 JOIN sys.columns rc ON rc.object_id = fkc.referenced_object_id AND rc.column_id = fkc.referenced_column_id
                 WHERE fkc.parent_object_id = c.object_id AND fkc.parent_column_id = c.column_id) fk
    LEFT JOIN sys.masked_columns mc ON mc.object_id = c.object_id AND mc.column_id = c.column_id
    WHERE t.is_ms_shipped = 0 AND t.temporal_type <> 1          -- sans les tables d'historique
    ORDER BY s.name, t.name, c.column_id;
END;
GO
PRINT N'06 — Procédures métier créées.';
GO

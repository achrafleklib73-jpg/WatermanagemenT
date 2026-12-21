/* =====================================================================================
   SIGIE — Fichier 08 : moteur de simulation et scénarios "et si ?"
   Notions : boucle WHILE + traitements ensemblistes, aléatoire contrôlé, une transaction
             par jour (imbricable), modèle physique simplifié (bilan hydrique, fonte,
             recharge des nappes, fuites cachées, contamination liée aux orages),
             SIMULATION DANS UNE TRANSACTION ANNULÉE : les variables TABLE survivent au ROLLBACK.

   Les données produites sont SYNTHÉTIQUES. Elles servent à démontrer le système et à
   entraîner les modèles ; elles doivent être remplacées par des mesures réelles.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO

-- @facteur_pluie : 1 = année normale, 0.6 = année sèche ; @delta_temp : réchauffement (°C)
-- @hydrologie_seule = 1 : uniquement pluie, neige, consommation, barrages, nappes (mode scénario, rapide)
CREATE OR ALTER PROCEDURE pilotage.sp_SimulerDonnees
    @date_debut DATE, @nb_jours INT, @facteur_pluie DECIMAL(4,2) = 1.00,
    @delta_temp DECIMAL(4,1) = 0, @hydrologie_seule BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @i INT = 0, @d DATE, @mois TINYINT, @temp_base DECIMAL(5,2), @tc INT,
            @js TINYINT, @ferie BIT, @ramadan BIT, @lib_ferie NVARCHAR(60),
            @id_b INT, @apport DECIMAL(12,4), @lacher DECIMAL(12,4), @evap DECIMAL(12,4),
            @aujourdhui DATE = CAST(GETDATE() AS DATE);
    -- variables TABLE (et non tables #temporaires) : pas de recompilation à chaque jour simulé
    DECLARE @meteo TABLE (id_region INT PRIMARY KEY, pluie DECIMAL(8,2), temp DECIMAL(6,2));
    DECLARE @alea TABLE (id_secteur INT PRIMARY KEY, r1 DECIMAL(6,4), r2 DECIMAL(6,4), r3 DECIMAL(6,4),
                         r4 DECIMAL(6,4), r5 DECIMAL(6,4), r6 DECIMAL(6,4));

    WHILE @i < @nb_jours
    BEGIN
        SET @d = DATEADD(DAY, @i, @date_debut);
        SET @mois = MONTH(@d);
        SET @temp_base = 19 + 8 * SIN(2 * PI() * (DATEPART(DAYOFYEAR, @d) - 110) / 365.0) + @delta_temp;
        SELECT @js = jour_semaine, @ferie = est_ferie, @ramadan = est_ramadan, @lib_ferie = libelle_ferie
        FROM ref.Calendrier WHERE date_jour = @d;
        SELECT @js = ISNULL(@js, DATEDIFF(DAY, '19000101', @d) % 7), @ferie = ISNULL(@ferie, 0), @ramadan = ISNULL(@ramadan, 0);

        SET @tc = @@TRANCOUNT;
        BEGIN TRY
            IF @tc = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION sp_SimJour;          -- une journée = tout ou rien

            /* 1) PLUIE + TEMPÉRATURE de chaque station (30 % de jours de pluie, plus en altitude) */
            INSERT INTO hydro.Pluviometrie (id_station, date_mesure, pluie_mm, temperature_c)
            SELECT s.id_station, @d,
                   CASE WHEN s.a1 < 0.30
                        THEN CAST(n.pluie_normale_mm / 9.0 * (0.2 + 1.6 * s.a2) * @facteur_pluie * (1 + s.altitude_m / 2000.0) AS DECIMAL(6,2))
                        ELSE 0 END,
                   CAST(@temp_base - s.altitude_m * 0.0065 + (s.a3 * 6 - 3) AS DECIMAL(4,1))
            FROM (SELECT sm.id_station, sm.id_region, sm.altitude_m,
                         ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS a1, ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS a2,
                         ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS a3
                  FROM hydro.Station_Meteo sm) s
            JOIN ref.Normale_Pluie n ON n.id_region = s.id_region AND n.mois = @mois
            WHERE NOT EXISTS (SELECT 1 FROM hydro.Pluviometrie p WHERE p.id_station = s.id_station AND p.date_mesure = @d);

            -- météo régionale du jour (réutilisée par toutes les étapes suivantes)
            DELETE FROM @meteo;
            INSERT INTO @meteo (id_region, pluie, temp)
            SELECT s.id_region, AVG(p.pluie_mm), AVG(p.temperature_c)
            FROM hydro.Pluviometrie p JOIN hydro.Station_Meteo s ON s.id_station = p.id_station
            WHERE p.date_mesure = @d
            GROUP BY s.id_region;

            /* 2) NEIGE : accumulation s'il fait froid, fonte au-dessus de 0 °C */
            INSERT INTO hydro.Enneigement (id_montagne, date_mesure, epaisseur_cm, surface_enneigee_km2, temperature_c)
            SELECT m.id_montagne, @d, e.epaisseur,
                   CAST(m.surface_bassin_km2 * 0.4 * CASE WHEN e.epaisseur >= 50 THEN 1.0 ELSE e.epaisseur / 50.0 END AS DECIMAL(10,2)),
                   t.temp
            FROM hydro.Montagne m
            CROSS APPLY (SELECT CAST(@temp_base - m.altitude_max_m * 0.0065 * 0.7 AS DECIMAL(4,1)) AS temp) t
            LEFT JOIN @meteo mt ON mt.id_region = m.id_region
            OUTER APPLY (SELECT en.epaisseur_cm FROM hydro.Enneigement en
                         WHERE en.id_montagne = m.id_montagne AND en.date_mesure = DATEADD(DAY, -1, @d)) hier
            CROSS APPLY (SELECT CAST(CASE WHEN v.val < 0 THEN 0 ELSE v.val END AS DECIMAL(6,2)) AS epaisseur
                         FROM (SELECT ISNULL(hier.epaisseur_cm, 0)
                                    + CASE WHEN t.temp < 2 THEN ISNULL(mt.pluie, 0) * 0.5 ELSE 0 END
                                    - CASE WHEN t.temp > 0 THEN t.temp * 0.8 ELSE 0 END AS val) v) e
            WHERE NOT EXISTS (SELECT 1 FROM hydro.Enneigement x WHERE x.id_montagne = m.id_montagne AND x.date_mesure = @d);

            /* 3) CONSOMMATION : chaleur, week-end, fêtes, Ramadan, pluie (irrigation), rationnement */
            INSERT INTO distrib.Consommation_Quotidienne (id_zone, date_conso, volume_m3)
            SELECT z.id_zone, @d,
                   CAST(z.besoin_ref_m3_jour * z.coef_restriction * f.facteur * (0.95 + 0.10 * z.alea) AS DECIMAL(14,2))
            FROM (SELECT zc.id_zone, zc.id_region, zc.type_zone, zc.besoin_ref_m3_jour, zc.coef_restriction,
                         ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS alea
                  FROM distrib.Zone_Consommation zc) z
            LEFT JOIN @meteo m ON m.id_region = z.id_region
            CROSS APPLY (SELECT CASE z.type_zone
                                    WHEN 'Urbaine' THEN (0.85 + 0.012 * (ISNULL(m.temp, 18) - 18))
                                                        * CASE WHEN @js >= 5 THEN 0.93 ELSE 1.0 END
                                                        * CASE WHEN @lib_ferie = N'Aïd al-Adha' THEN 1.15
                                                               WHEN @ferie = 1 THEN 0.95 ELSE 1.0 END
                                                        * CASE WHEN @ramadan = 1 THEN 1.03 ELSE 1.0 END
                                    WHEN 'Industrielle' THEN CASE WHEN @js >= 5 OR @ferie = 1 THEN 0.60 ELSE 1.0 END
                                    ELSE (0.60 + 0.04 * (ISNULL(m.temp, 18) - 18)) * CASE WHEN ISNULL(m.pluie, 0) > 5 THEN 0.4 ELSE 1.0 END
                                END AS brut) fb
            CROSS APPLY (SELECT CASE WHEN fb.brut < 0.15 THEN 0.15 ELSE fb.brut END AS facteur) f
            WHERE NOT EXISTS (SELECT 1 FROM distrib.Consommation_Quotidienne c WHERE c.id_zone = z.id_zone AND c.date_conso = @d);

            /* 4) EAU DE MER : 75 à 95 % de la capacité */
            INSERT INTO mer.Production_Dessalement (id_station_dess, date_prod, volume_m3, statut)
            SELECT sd.id_station_dess, @d, CAST(sd.capacite_m3_jour * (0.75 + 0.20 * sd.alea) AS DECIMAL(12,2)), 'Realisee'
            FROM (SELECT x.id_station_dess, x.capacite_m3_jour, ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS alea
                  FROM mer.Station_Dessalement x) sd
            WHERE NOT EXISTS (SELECT 1 FROM mer.Production_Dessalement p
                              WHERE p.id_station_dess = sd.id_station_dess AND p.date_prod = @d AND p.statut = 'Realisee');

            /* 5) BARRAGES : apports (pluie 3 jours + fonte + débit de base), lâchers, évaporation */
            SET @id_b = (SELECT MIN(id_barrage) FROM hydro.Barrage);
            WHILE @id_b IS NOT NULL
            BEGIN
                IF NOT EXISTS (SELECT 1 FROM hydro.Mesure_Barrage WHERE id_barrage = @id_b AND date_mesure >= @d)
                BEGIN
                    SELECT @apport = CAST(hydro.fn_PluieCumulee(b.id_region, DATEADD(DAY, -2, @d), @d) / 3.0
                                              * b.surface_bassin_km2 * b.coef_ruissellement / 1000.0
                                          + hydro.fn_ApportFonteNeige(b.id_montagne, @d)
                                          + b.surface_bassin_km2 * 0.000005 AS DECIMAL(12,4)),
                           @evap = CAST(b.volume_actuel_mm3 * 0.0003
                                        * CASE WHEN ISNULL(mt.temp, 15) > 0 THEN ISNULL(mt.temp, 15) / 20.0 ELSE 0 END AS DECIMAL(12,4))
                    FROM hydro.Barrage b LEFT JOIN @meteo mt ON mt.id_region = b.id_region
                    WHERE b.id_barrage = @id_b;

                    SELECT @lacher = CAST(ISNULL(SUM(c.volume_m3 * bz.part_pct / 100.0), 0) / 1000000.0 AS DECIMAL(12,4))
                    FROM distrib.Barrage_Zone bz
                    JOIN distrib.Consommation_Quotidienne c ON c.id_zone = bz.id_zone AND c.date_conso = @d
                    WHERE bz.id_barrage = @id_b;

                    EXEC hydro.sp_AjouterMesureBarrage @id_b, @d, @apport, @lacher, @evap;
                END;
                SET @id_b = (SELECT MIN(id_barrage) FROM hydro.Barrage WHERE id_barrage > @id_b);
            END;

            /* 6) NAPPES : pompage des zones raccordées, recharge par infiltration de la pluie
                  Δprofondeur (m) = (prélèvement - recharge) / (surface x porosité efficace) */
            INSERT INTO hydro.Mesure_Nappe (id_nappe, date_mesure, profondeur_m, prelevement_m3, recharge_m3)
            SELECT n.id_nappe, @d,
                   CAST(n.profondeur_actuelle_m + (pr.prel - rc.rech) / (n.superficie_km2 * 1000000.0 * n.porosite_efficace) AS DECIMAL(9,4)),
                   pr.prel, rc.rech
            FROM hydro.Nappe n
            LEFT JOIN @meteo mt ON mt.id_region = n.id_region
            CROSS APPLY (SELECT CAST(ISNULL(SUM(c.volume_m3 * nz.part_pct / 100.0), 0) AS DECIMAL(14,2)) AS prel
                         FROM distrib.Nappe_Zone nz
                         JOIN distrib.Consommation_Quotidienne c ON c.id_zone = nz.id_zone AND c.date_conso = @d
                         WHERE nz.id_nappe = n.id_nappe) pr
            CROSS APPLY (SELECT CAST(ISNULL(mt.pluie, 0) * n.superficie_km2 * n.coef_infiltration * 1000 AS DECIMAL(14,2)) AS rech) rc
            WHERE NOT EXISTS (SELECT 1 FROM hydro.Mesure_Nappe x WHERE x.id_nappe = n.id_nappe AND x.date_mesure = @d);

            IF @hydrologie_seule = 0
            BEGIN
                /* 7) RÉSEAU : fuites cachées + mesures des secteurs */
                DELETE FROM @alea;
                INSERT INTO @alea (id_secteur, r1, r2, r3, r4, r5, r6)
                SELECT s.id_secteur, ABS(CHECKSUM(NEWID()) % 10000) / 10000.0, ABS(CHECKSUM(NEWID()) % 1000) / 1000.0,
                       ABS(CHECKSUM(NEWID()) % 1000) / 1000.0, ABS(CHECKSUM(NEWID()) % 1000) / 1000.0,
                       ABS(CHECKSUM(NEWID()) % 1000) / 1000.0, ABS(CHECKSUM(NEWID()) % 1000) / 1000.0
                FROM distrib.Secteur_Reseau s;

                -- une nouvelle fuite démarre avec une probabilité de 0,6 % par jour et par secteur
                INSERT INTO distrib.Evenement_Fuite (id_secteur, date_debut, date_fin, debit_m3h, origine)
                SELECT s.id_secteur, @d, DATEADD(DAY, 4 + CAST(a.r2 * 21 AS INT), @d),
                       CAST(s.mnf_ref_m3h * (0.05 + 0.25 * a.r3) AS DECIMAL(8,2)), 'SIMULATION'
                FROM distrib.Secteur_Reseau s JOIN @alea a ON a.id_secteur = s.id_secteur
                WHERE a.r1 < 0.006
                  AND NOT EXISTS (SELECT 1 FROM distrib.Evenement_Fuite f WHERE f.id_secteur = s.id_secteur AND @d BETWEEN f.date_debut AND f.date_fin);

                INSERT INTO distrib.Mesure_Secteur (id_secteur, date_mesure, volume_injecte_m3, volume_facture_m3, debit_nocturne_min_m3h, pression_moy_bar)
                SELECT s.id_secteur, @d,
                       CAST(v.autorise + v.autorise * s.taux_pertes_base / (1 - s.taux_pertes_base) * (0.9 + 0.2 * a.r4) + ISNULL(f.debit, 0) * 24 AS DECIMAL(14,2)),
                       CAST(v.autorise * (0.96 + 0.02 * a.r5) AS DECIMAL(14,2)),
                       -- débit de nuit : bruit de mesure, niveau d'activité, usages NOCTURNES LÉGITIMES (arrosage et
                       -- climatisation les nuits chaudes, repas du shour pendant le Ramadan) + fuite éventuelle
                       CAST(s.mnf_ref_m3h * (0.92 + 0.16 * a.r6) * (0.7 + 0.3 * v.autorise / v.ref)
                            * (1 + 0.015 * IIF(ISNULL(mt.temp, 18) > 22, ISNULL(mt.temp, 18) - 22, 0))
                            * IIF(@ramadan = 1, 1.20, 1.0)
                            + ISNULL(f.debit, 0) AS DECIMAL(8,2)),
                       CAST(s.pression_ref_bar * (0.97 + 0.06 * a.r2) - 0.4 * ISNULL(f.debit, 0) / s.mnf_ref_m3h AS DECIMAL(4,2))
                FROM distrib.Secteur_Reseau s
                JOIN @alea a ON a.id_secteur = s.id_secteur
                JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
                LEFT JOIN @meteo mt ON mt.id_region = z.id_region
                JOIN distrib.Consommation_Quotidienne c ON c.id_zone = s.id_zone AND c.date_conso = @d
                CROSS APPLY (SELECT c.volume_m3 * s.part_zone_pct / 100.0 AS autorise,
                                    z.besoin_ref_m3_jour * s.part_zone_pct / 100.0 AS ref) v
                OUTER APPLY (SELECT SUM(fu.debit_m3h) AS debit FROM distrib.Evenement_Fuite fu
                             WHERE fu.id_secteur = s.id_secteur AND @d BETWEEN fu.date_debut AND fu.date_fin) f
                WHERE NOT EXISTS (SELECT 1 FROM distrib.Mesure_Secteur x WHERE x.id_secteur = s.id_secteur AND x.date_mesure = @d);

                /* 8) QUALITÉ : les orages troublent l'eau, consomment le chlore et favorisent les bactéries.
                      Le résultat bactériologique n'est connu que 48 h après le prélèvement. */
                INSERT INTO qualite.Analyse (id_point, date_prelevement, ph, turbidite_ntu, chlore_mgl, nitrates_mgl,
                                             conductivite_uscm, temperature_c, coliformes_ufc)
                SELECT q.id_point, @d, q.ph, q.turb, q.chlore, q.no3, q.cond, q.temp_eau,
                       CASE WHEN DATEDIFF(DAY, @d, @aujourdhui) <= 2 THEN NULL
                            WHEN q.r_contam < 1.0 / (1.0 + EXP(-(-6.0 + 0.55 * q.turb + 3.0 * IIF(q.chlore < 0.2, 1, 0)
                                                                 - 2.5 * q.chlore + 0.06 * (q.temp_eau - 15)
                                                                 + IIF(q.type_point = 'RESEAU', 0.8, 0))))
                            THEN 1 + CAST(q.r_nb * 40 AS INT) ELSE 0 END
                FROM (
                    SELECT p.id_point, p.type_point, x.r_contam, x.r_nb,
                           CAST(CASE WHEN p.type_point = 'DESSALEMENT' THEN 7.9 + (x.r1 - 0.5) * 0.4 ELSE 7.4 + (x.r1 - 0.5) * 0.6 END
                                + IIF(x.r2 < 0.004, 1.3, 0) AS DECIMAL(4,2)) AS ph,
                           t.turb,
                           CAST(IIF(c.chl < 0, 0, c.chl) AS DECIMAL(5,2)) AS chlore,
                           CAST(CASE WHEN p.type_point = 'DESSALEMENT' THEN 2 + x.r4 * 2
                                     ELSE (CASE r.code WHEN 'CAS' THEN 18 WHEN 'BMK' THEN 32 ELSE 28 END) * (0.8 + 0.4 * x.r4)
                                          + IIF(r.code IN ('BMK','SMA'), p3.pluie3 * 0.2, 0) END AS DECIMAL(6,2)) AS no3,
                           CAST(CASE WHEN p.type_point = 'DESSALEMENT' THEN 350 ELSE CASE r.code WHEN 'CAS' THEN 1100 WHEN 'BMK' THEN 900 ELSE 1500 END END
                                * (0.85 + 0.30 * x.r5) AS DECIMAL(7,1)) AS cond,
                           CAST(0.6 * ISNULL(mt.temp, 18) + 6 + (x.r6 - 0.5) * 2 AS DECIMAL(4,1)) AS temp_eau
                    FROM qualite.Point_Controle p
                    JOIN ref.Region r ON r.id_region = p.id_region
                    LEFT JOIN @meteo mt ON mt.id_region = p.id_region
                    CROSS APPLY (SELECT hydro.fn_PluieCumulee(p.id_region, DATEADD(DAY, -2, @d), @d) AS pluie3) p3
                    CROSS APPLY (SELECT ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS r1, ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS r2,
                                        ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS r3, ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS r4,
                                        ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS r5, ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS r6,
                                        ABS(CHECKSUM(NEWID()) % 10000) / 10000.0 AS r_contam, ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS r_nb,
                                        ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS r_pic) x
                    CROSS APPLY (SELECT CAST(CASE p.type_point WHEN 'SORTIE_TRAITEMENT' THEN 0.4 WHEN 'RESERVOIR' THEN 0.6
                                                               WHEN 'RESEAU' THEN 0.9 ELSE 0.15 END * (0.7 + 0.6 * x.r3)
                                             + IIF(p.type_point = 'DESSALEMENT', 0, p3.pluie3 * 0.05)
                                             + IIF(x.r_pic < 0.01, 4 + x.r1 * 6, 0) AS DECIMAL(7,2)) AS turb) t
                    CROSS APPLY (SELECT CASE p.type_point WHEN 'SORTIE_TRAITEMENT' THEN 0.8 WHEN 'RESERVOIR' THEN 0.6
                                                          WHEN 'RESEAU' THEN 0.45 ELSE 0.7 END
                                        - 0.015 * (ISNULL(mt.temp, 18) - 15) - 0.05 * t.turb + (x.r2 - 0.5) * 0.3 AS chl) c
                    WHERE NOT EXISTS (SELECT 1 FROM qualite.Analyse a WHERE a.id_point = p.id_point AND a.date_prelevement = @d)
                ) q;

                /* 9) ÉPURATION : eaux usées = 72 % de la consommation urbaine (+ eaux de pluie : réseau unitaire) */
                INSERT INTO assain.Traitement_STEP (id_step, date_traitement, volume_entrant_m3, volume_traite_m3, volume_reutilise_m3, dbo5_sortie_mgl)
                SELECT s.id_step, @d, e.entrant, e.traite,
                       CAST(e.traite * CASE WHEN s.niveau_traitement = 'Tertiaire'
                                            THEN IIF(@mois BETWEEN 5 AND 9, 0.45, 0.25) ELSE IIF(@mois BETWEEN 5 AND 9, 0.15, 0.08) END AS DECIMAL(12,2)),
                       CAST(IIF(s.niveau_traitement = 'Tertiaire', 10, 25) * (0.8 + 0.4 * x.r1)
                            * (1 + 0.5 * IIF(e.entrant > s.capacite_m3_jour, 1, 0)) AS DECIMAL(6,2))
                FROM assain.Station_Epuration s
                JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
                JOIN distrib.Consommation_Quotidienne c ON c.id_zone = s.id_zone AND c.date_conso = @d
                LEFT JOIN @meteo mt ON mt.id_region = z.id_region
                CROSS APPLY (SELECT ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS r1, ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS r2) x
                CROSS APPLY (SELECT CAST(c.volume_m3 * 0.72 * (0.95 + 0.10 * x.r2) * (1 + ISNULL(mt.pluie, 0) * 0.01) AS DECIMAL(12,2)) AS entrant) en
                CROSS APPLY (SELECT en.entrant,
                                    CAST(IIF(en.entrant > s.capacite_m3_jour, s.capacite_m3_jour, en.entrant) AS DECIMAL(12,2)) AS traite) e
                WHERE NOT EXISTS (SELECT 1 FROM assain.Traitement_STEP t WHERE t.id_step = s.id_step AND t.date_traitement = @d);

                /* 10) FACTURATION : le dernier jour du mois */
                IF @d = EOMONTH(@d)
                    EXEC distrib.sp_GenererFactures @periode = @d, @afficher = 0;
            END;

            IF @tc = 0 COMMIT TRANSACTION;
        END TRY
        BEGIN CATCH
            IF XACT_STATE() = -1 OR (XACT_STATE() = 1 AND @tc = 0) ROLLBACK TRANSACTION;
            ELSE IF XACT_STATE() = 1 ROLLBACK TRANSACTION sp_SimJour;
            EXEC audit.sp_LogErreur @contexte = N'pilotage.sp_SimulerDonnees';
            THROW;
        END CATCH;

        SET @i += 1;
        IF @i % 100 = 0 RAISERROR (N'Simulation : %d jours générés...', 0, 1, @i) WITH NOWAIT;
    END;
END;
GO

/* -------------------------------------------------------------------------------------
   SCÉNARIO "ET SI ?" : on simule l'avenir DANS une transaction, on mémorise le résultat
   dans une variable TABLE, puis on annule tout (ROLLBACK). Les variables TABLE ne sont pas
   concernées par le ROLLBACK : la base reste intacte, seul le résultat est conservé.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE pilotage.sp_SimulerScenario
    @nom NVARCHAR(100), @nb_jours INT = 180, @facteur_pluie DECIMAL(4,2) = 1.0,
    @delta_temp DECIMAL(4,1) = 0, @reduction_conso_pct DECIMAL(5,2) = 0,
    @id_scenario INT = NULL OUTPUT, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT > 0 THROW 50110, N'Un scénario doit être lancé hors transaction (il annule ses propres modifications).', 1;
    IF @nb_jours NOT BETWEEN 7 AND 730 THROW 50111, N'Horizon du scénario : entre 7 et 730 jours.', 1;
    IF @reduction_conso_pct NOT BETWEEN 0 AND 60 THROW 50112, N'Réduction de consommation : entre 0 et 60 %.', 1;

    DECLARE @debut DATE = DATEADD(DAY, 1, (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage)),
            @t0 DATETIME2(3) = SYSDATETIME();
    DECLARE @resultat TABLE (id_barrage INT PRIMARY KEY, volume_initial_mm3 DECIMAL(12,2), volume_final_mm3 DECIMAL(12,2),
                             taux_final_pct DECIMAL(5,2), taux_min_pct DECIMAL(5,2), jours_sous_critique INT, date_seuil_critique DATE);
    DECLARE @trajectoire TABLE (id_barrage INT, date_mesure DATE, taux_pct DECIMAL(5,2));

    BEGIN TRY
        BEGIN TRANSACTION;

        UPDATE distrib.Zone_Consommation SET coef_restriction = CAST(coef_restriction * (1 - @reduction_conso_pct / 100.0) AS DECIMAL(3,2))
        WHERE @reduction_conso_pct > 0;

        INSERT INTO @resultat (id_barrage, volume_initial_mm3)
        SELECT id_barrage, volume_actuel_mm3 FROM hydro.Barrage;

        EXEC pilotage.sp_SimulerDonnees @date_debut = @debut, @nb_jours = @nb_jours, @facteur_pluie = @facteur_pluie,
                                        @delta_temp = @delta_temp, @hydrologie_seule = 1;

        INSERT INTO @trajectoire
        SELECT m.id_barrage, m.date_mesure, CAST(m.volume_mm3 * 100.0 / b.capacite_mm3 AS DECIMAL(5,2))
        FROM hydro.Mesure_Barrage m JOIN hydro.Barrage b ON b.id_barrage = m.id_barrage
        WHERE m.date_mesure >= @debut;

        UPDATE r SET volume_final_mm3 = b.volume_actuel_mm3, taux_final_pct = b.taux_pct,
                     taux_min_pct = t.taux_min, jours_sous_critique = t.jours_crit, date_seuil_critique = t.premier_crit
        FROM @resultat r
        JOIN hydro.Barrage b ON b.id_barrage = r.id_barrage
        CROSS APPLY (SELECT MIN(tr.taux_pct) AS taux_min,
                            SUM(CASE WHEN tr.taux_pct < bb.seuil_critique_pct THEN 1 ELSE 0 END) AS jours_crit,
                            MIN(CASE WHEN tr.taux_pct < bb.seuil_critique_pct THEN tr.date_mesure END) AS premier_crit
                     FROM @trajectoire tr JOIN hydro.Barrage bb ON bb.id_barrage = tr.id_barrage
                     WHERE tr.id_barrage = r.id_barrage) t;

        ROLLBACK TRANSACTION;                        -- la base revient à son état initial
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        EXEC audit.sp_LogErreur @contexte = N'pilotage.sp_SimulerScenario';
        THROW;
    END CATCH;

    INSERT INTO pilotage.Scenario (nom, parametres, duree_ms)
    VALUES (@nom,
            (SELECT @nb_jours AS nb_jours, @facteur_pluie AS facteur_pluie, @delta_temp AS delta_temp_c,
                    @reduction_conso_pct AS reduction_conso_pct, @debut AS date_debut FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            DATEDIFF(MILLISECOND, @t0, SYSDATETIME()));
    SET @id_scenario = SCOPE_IDENTITY();

    INSERT INTO pilotage.Scenario_Resultat (id_scenario, id_barrage, volume_initial_mm3, volume_final_mm3, taux_final_pct,
                                            taux_min_pct, jours_sous_critique, date_seuil_critique)
    SELECT @id_scenario, id_barrage, volume_initial_mm3, volume_final_mm3, taux_final_pct, taux_min_pct, jours_sous_critique, date_seuil_critique
    FROM @resultat;

    IF @afficher = 1
    BEGIN
        SELECT s.nom AS scenario, b.nom AS barrage, r.volume_initial_mm3, r.volume_final_mm3,
               CAST(r.volume_initial_mm3 * 100.0 / b.capacite_mm3 AS DECIMAL(5,2)) AS taux_initial_pct,
               r.taux_final_pct, r.taux_min_pct, r.jours_sous_critique, r.date_seuil_critique
        FROM pilotage.Scenario_Resultat r
        JOIN pilotage.Scenario s ON s.id_scenario = r.id_scenario
        JOIN hydro.Barrage b ON b.id_barrage = r.id_barrage
        WHERE r.id_scenario = @id_scenario
        ORDER BY r.taux_final_pct;

        -- trajectoire hebdomadaire (pour un graphique)
        SELECT b.nom AS barrage, t.date_mesure, t.taux_pct
        FROM @trajectoire t JOIN hydro.Barrage b ON b.id_barrage = t.id_barrage
        WHERE DATEDIFF(DAY, @debut, t.date_mesure) % 7 = 0
        ORDER BY b.nom, t.date_mesure;
    END;
END;
GO
PRINT N'08 — Moteur de simulation et scénarios créés.';
GO

/* =====================================================================================
   SIGIE — Fichier 11 : modules avancés (version 2.1), issus de l'état de l'art
   (voir docs/ETAT_DE_L_ART.md pour les sources)

   1. Indice de précipitation standardisé (SPI, recommandé par l'OMM) — approximation normale
   2. Bilan d'eau IWA et indice de fuites structurelles ILI = CARL / UARL
   3. Courbes de gestion des barrages et optimisation des transferts inter-bassins
   4. Plan hebdomadaire de dessalement à partir d'une prévision probabiliste (quantiles)
   5. Compteurs suspects (autoencodeur) : import des scores, contrôles priorisés
   6. Surveillance de la dérive des modèles en production (MLOps)
   7. Indicateurs avancés et nouvelles étapes du traitement quotidien
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO

/* =====================================================================================
   1. SPI — Standardized Precipitation Index
      SPI = (P - µ) / σ sur une fenêtre glissante de N mois. µ = normale journalisée exacte
      (calendrier x normales mensuelles). L'OMM ajuste une loi gamma sur 30 ans d'historique ;
      faute de cet historique, on utilise une approximation normale (σ = CV x µ, paramétrable).
   ===================================================================================== */
CREATE OR ALTER FUNCTION hydro.fn_SPI (@id_region INT, @date DATE, @nb_mois TINYINT)
RETURNS DECIMAL(5,2)
AS
BEGIN
    DECLARE @debut DATE = DATEADD(DAY, -(@nb_mois * 30) + 1, @date);
    DECLARE @mu FLOAT = (SELECT SUM(n.pluie_normale_mm * 1.0 / DAY(EOMONTH(c.date_jour)))
                         FROM ref.Calendrier c
                         JOIN ref.Normale_Pluie n ON n.id_region = @id_region AND n.mois = c.mois
                         WHERE c.date_jour BETWEEN @debut AND @date);
    IF @mu IS NULL OR @mu < 5 RETURN NULL;                 -- saison sèche : indice non significatif
    DECLARE @p FLOAT = hydro.fn_PluieCumulee(@id_region, @debut, @date);
    DECLARE @sigma FLOAT = ref.fn_Param('SPI_CV_3MOIS') * @mu * SQRT(3.0 / @nb_mois);   -- un cumul court varie plus
    RETURN CAST((@p - @mu) / @sigma AS DECIMAL(5,2));
END;
GO

-- Catégories de McKee et al. (1993), reprises par le guide SPI de l'OMM (n° 1090)
CREATE OR ALTER FUNCTION hydro.fn_ClasseSPI (@spi DECIMAL(5,2))
RETURNS NVARCHAR(30)
AS
BEGIN
    RETURN CASE WHEN @spi IS NULL  THEN N'Non calculé (saison sèche)'
                WHEN @spi >= 2     THEN N'Extrêmement humide'
                WHEN @spi >= 1.5   THEN N'Très humide'
                WHEN @spi >= 1     THEN N'Modérément humide'
                WHEN @spi > -1     THEN N'Proche de la normale'
                WHEN @spi > -1.5   THEN N'Modérément sec'
                WHEN @spi > -2     THEN N'Très sec'
                ELSE                    N'Extrêmement sec' END;
END;
GO

CREATE OR ALTER VIEW hydro.vw_IndiceSPI
AS
WITH dates AS (
    SELECT t.d FROM (SELECT DISTINCT TOP (12) EOMONTH(date_jour) AS d
                     FROM ref.Calendrier
                     WHERE EOMONTH(date_jour) <= (SELECT MAX(date_mesure) FROM hydro.Pluviometrie)
                     ORDER BY d DESC) t
    UNION
    SELECT MAX(date_mesure) FROM hydro.Pluviometrie)
SELECT r.code, r.nom AS region, d.d AS date_calcul,
       hydro.fn_SPI(r.id_region, d.d, 1) AS spi_1_mois,
       hydro.fn_SPI(r.id_region, d.d, 3) AS spi_3_mois,
       hydro.fn_ClasseSPI(hydro.fn_SPI(r.id_region, d.d, 3)) AS classe_spi_3_mois
FROM ref.Region r CROSS JOIN dates d;
GO

/* =====================================================================================
   2. BILAN D'EAU IWA et ILI (Infrastructure Leakage Index)
      UARL (L/jour) = (18 x Lm + 0,8 x Nc + 25 x Lp) x P
        Lm : longueur de réseau (km), Nc : nombre de branchements, Lp : conduites privées (km),
        P  : pression moyenne (m de colonne d'eau = bar x 10,2)
      CARL = volume entrant - consommation autorisée facturée - pertes apparentes
      ILI  = CARL / UARL (1 = minimum technique ; 1,5 = référence européenne)
   ===================================================================================== */
CREATE OR ALTER FUNCTION distrib.fn_ILI (@id_secteur INT, @debut DATE, @fin DATE)
RETURNS DECIMAL(8,2)
AS
BEGIN
    DECLARE @inj FLOAT, @fact FLOAT, @pression FLOAT, @n INT, @uarl FLOAT;
    SELECT @inj = SUM(volume_injecte_m3), @fact = SUM(volume_facture_m3), @pression = AVG(pression_moy_bar), @n = COUNT(*)
    FROM distrib.Mesure_Secteur WHERE id_secteur = @id_secteur AND date_mesure BETWEEN @debut AND @fin;
    IF @n = 0 RETURN NULL;

    SELECT @uarl = (18.0 * longueur_reseau_km + 0.8 * nb_branchements
                    + 25.0 * nb_branchements * ref.fn_Param('LONGUEUR_BRANCHEMENT_M') / 1000.0) * (@pression * 10.2)
    FROM distrib.Secteur_Reseau WHERE id_secteur = @id_secteur;

    RETURN CAST(((@inj - @fact - @fact * ref.fn_Param('PERTES_APPARENTES_PCT') / 100.0) * 1000.0 / @n) / NULLIF(@uarl, 0) AS DECIMAL(8,2));
END;
GO

CREATE OR ALTER VIEW distrib.vw_BilanEauIWA
AS
WITH b AS (SELECT MAX(date_mesure) AS fin FROM distrib.Mesure_Secteur),
agg AS (
    SELECT m.id_secteur, SUM(m.volume_injecte_m3) AS entree, SUM(m.volume_facture_m3) AS facture, COUNT(*) AS jours
    FROM distrib.Mesure_Secteur m CROSS JOIN b
    WHERE m.date_mesure > DATEADD(DAY, -30, b.fin) AND m.date_mesure <= b.fin
    GROUP BY m.id_secteur)
SELECT s.id_secteur, s.code, s.nom AS secteur, s.longueur_reseau_km, s.nb_branchements,
       CAST(a.entree AS DECIMAL(14,0))                                                         AS volume_entree_m3,
       CAST(a.facture AS DECIMAL(14,0))                                                        AS conso_autorisee_facturee_m3,
       CAST(a.facture * ref.fn_Param('PERTES_APPARENTES_PCT') / 100.0 AS DECIMAL(14,0))        AS pertes_apparentes_m3,
       CAST(a.entree - a.facture * (1 + ref.fn_Param('PERTES_APPARENTES_PCT') / 100.0) AS DECIMAL(14,0)) AS pertes_reelles_m3,
       CAST((a.entree - a.facture) * 100.0 / a.entree AS DECIMAL(5,1))                         AS eau_non_facturee_pct,
       CAST((a.entree - a.facture * (1 + ref.fn_Param('PERTES_APPARENTES_PCT') / 100.0)) * 1000.0 / a.jours / s.nb_branchements AS DECIMAL(8,1))
                                                                                               AS pertes_reelles_l_branchement_jour,
       i.ili,
       CASE WHEN i.ili <= ref.fn_Param('ILI_EXCELLENT')  THEN N'Excellent (référence UE)'
            WHEN i.ili <= ref.fn_Param('ILI_ACCEPTABLE') THEN N'Acceptable'
            WHEN i.ili <= ref.fn_Param('ILI_FAIBLE')     THEN N'Faible : réduire les pertes'
            ELSE N'Très faible : plan de renouvellement' END                                   AS classe_ili
FROM distrib.Secteur_Reseau s
JOIN agg a ON a.id_secteur = s.id_secteur
CROSS JOIN b
CROSS APPLY (SELECT distrib.fn_ILI(s.id_secteur, DATEADD(DAY, -29, b.fin), b.fin) AS ili) i;
GO

/* =====================================================================================
   3. COURBES DE GESTION ET TRANSFERTS INTER-BASSINS
   ===================================================================================== */
CREATE OR ALTER VIEW hydro.vw_PositionCourbeGestion
AS
SELECT b.id_barrage, b.nom AS barrage, m.derniere AS date_mesure, b.taux_pct, cg.taux_cible_pct,
       CAST(b.taux_pct - cg.taux_cible_pct AS DECIMAL(6,2)) AS ecart_points,
       CAST((b.taux_pct - cg.taux_cible_pct) / 100.0 * b.capacite_mm3 AS DECIMAL(10,1)) AS ecart_mm3,
       CASE WHEN b.taux_pct < cg.taux_cible_pct THEN 'SOUS_LA_COURBE' ELSE 'CONFORME' END AS statut
FROM hydro.Barrage b
CROSS APPLY (SELECT MAX(date_mesure) AS derniere FROM hydro.Mesure_Barrage WHERE id_barrage = b.id_barrage) m
JOIN hydro.Courbe_Gestion cg ON cg.id_barrage = b.id_barrage AND cg.mois = MONTH(m.derniere);
GO

-- Optimisation gloutonne : chaque barrage sous sa courbe reçoit de l'eau des donneurs au-dessus de
-- leur courbe (+ marge), en respectant la capacité des liaisons et en privilégiant l'énergie la plus faible.
-- @executer = 0 : proposition seule ; 1 : exécution transactionnelle (volumes mis à jour + journal).
CREATE OR ALTER PROCEDURE pilotage.sp_OptimiserTransferts
    @date DATE = NULL, @executer BIT = 0, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET @date = ISNULL(@date, (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage));
    DECLARE @tc INT = @@TRANCOUNT, @marge FLOAT = ref.fn_Param('MARGE_DONNEUR_PCT'),
            @horizon INT = ref.fn_Param('HORIZON_TRANSFERT_JOURS');
    DECLARE @etat TABLE (id_barrage INT PRIMARY KEY, nom NVARCHAR(100), besoin FLOAT, surplus FLOAT);
    DECLARE @plan TABLE (id_liaison INT, volume FLOAT, energie_mwh FLOAT, justification NVARCHAR(400));
    DECLARE @id_l INT, @src INT, @cib INT, @cap FLOAT, @kwh FLOAT, @lib NVARCHAR(150), @v FLOAT, @b FLOAT, @s FLOAT;

    INSERT INTO @etat
    SELECT b.id_barrage, b.nom,
           IIF(cg.taux_cible_pct * b.capacite_mm3 / 100.0 > b.volume_actuel_mm3, cg.taux_cible_pct * b.capacite_mm3 / 100.0 - b.volume_actuel_mm3, 0),
           IIF(b.volume_actuel_mm3 > (cg.taux_cible_pct + @marge) * b.capacite_mm3 / 100.0,
               b.volume_actuel_mm3 - (cg.taux_cible_pct + @marge) * b.capacite_mm3 / 100.0, 0)
    FROM hydro.Barrage b
    JOIN hydro.Courbe_Gestion cg ON cg.id_barrage = b.id_barrage AND cg.mois = MONTH(@date);

    DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
        SELECT l.id_liaison, l.id_barrage_source, l.id_barrage_cible, l.capacite_mm3_jour, l.energie_kwh_m3, l.libelle
        FROM hydro.Liaison_Transfert l JOIN @etat e ON e.id_barrage = l.id_barrage_cible
        ORDER BY e.besoin DESC, l.energie_kwh_m3;                 -- le plus grand déficit d'abord, l'énergie la plus faible d'abord
    OPEN cur;
    FETCH NEXT FROM cur INTO @id_l, @src, @cib, @cap, @kwh, @lib;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SELECT @b = besoin FROM @etat WHERE id_barrage = @cib;
        SELECT @s = surplus FROM @etat WHERE id_barrage = @src;
        SET @v = (SELECT MIN(x) FROM (VALUES (@b), (@s), (@cap * @horizon)) t(x));
        IF @v > 0.01
        BEGIN
            INSERT INTO @plan VALUES (@id_l, @v, @v * 1000000 * @kwh / 1000.0,
                   CONCAT(@lib, N' : ', CAST(@v AS DECIMAL(10,2)), N' Mm³ sur ', @horizon, N' jours pour ramener le barrage cible vers sa courbe de gestion.'));
            UPDATE @etat SET besoin = besoin - @v WHERE id_barrage = @cib;
            UPDATE @etat SET surplus = surplus - @v WHERE id_barrage = @src;
        END;
        FETCH NEXT FROM cur INTO @id_l, @src, @cib, @cap, @kwh, @lib;
    END;
    CLOSE cur;
    DEALLOCATE cur;

    BEGIN TRY
        IF @tc = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION sp_Transferts;
        DELETE FROM pilotage.Plan_Transfert WHERE date_plan = @date AND statut = 'Propose';
        INSERT INTO pilotage.Plan_Transfert (date_plan, id_liaison, volume_mm3, nb_jours, energie_mwh, statut, justification)
        SELECT @date, id_liaison, volume, @horizon, energie_mwh, IIF(@executer = 1, 'Execute', 'Propose'), justification FROM @plan;

        IF @executer = 1
        BEGIN
            UPDATE b SET volume_actuel_mm3 = b.volume_actuel_mm3 - x.v
            FROM hydro.Barrage b JOIN (SELECT l.id_barrage_source AS id, SUM(p.volume) AS v FROM @plan p
                                       JOIN hydro.Liaison_Transfert l ON l.id_liaison = p.id_liaison GROUP BY l.id_barrage_source) x ON x.id = b.id_barrage;
            UPDATE b SET volume_actuel_mm3 = IIF(b.volume_actuel_mm3 + x.v > b.capacite_mm3, b.capacite_mm3, b.volume_actuel_mm3 + x.v)
            FROM hydro.Barrage b JOIN (SELECT l.id_barrage_cible AS id, SUM(p.volume) AS v FROM @plan p
                                       JOIN hydro.Liaison_Transfert l ON l.id_liaison = p.id_liaison GROUP BY l.id_barrage_cible) x ON x.id = b.id_barrage;
            INSERT INTO audit.Journal_Operation (operation, details)
            SELECT 'TRANSFERT', LEFT(justification, 500) FROM @plan;
        END;

        -- barrages encore sous leur courbe faute de donneur : alerte
        INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_barrage, message)
        SELECT @date, 'COURBE_GESTION', 'Attention', b.id_region, b.id_barrage,
               CONCAT(N'Barrage ', b.nom, N' sous sa courbe de gestion : il manque ', CAST(e.besoin AS DECIMAL(10,1)),
                      N' Mm³ que les transferts possibles ne couvrent pas. Rationnement ou dessalement à renforcer.')
        FROM @etat e JOIN hydro.Barrage b ON b.id_barrage = e.id_barrage
        WHERE e.besoin > 0.5
          AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a WHERE a.id_barrage = b.id_barrage AND a.categorie = 'COURBE_GESTION' AND a.traitee = 0);
        IF @tc = 0 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() = -1 OR (XACT_STATE() = 1 AND @tc = 0) ROLLBACK TRANSACTION;
        ELSE IF XACT_STATE() = 1 ROLLBACK TRANSACTION sp_Transferts;
        EXEC audit.sp_LogErreur @contexte = N'pilotage.sp_OptimiserTransferts';
        THROW;
    END CATCH;

    IF @afficher = 1
    BEGIN
        SELECT bs.nom AS source, bc.nom AS cible, CAST(p.volume AS DECIMAL(10,2)) AS volume_mm3, @horizon AS nb_jours,
               CAST(p.energie_mwh AS DECIMAL(12,0)) AS energie_mwh, p.justification
        FROM @plan p JOIN hydro.Liaison_Transfert l ON l.id_liaison = p.id_liaison
        JOIN hydro.Barrage bs ON bs.id_barrage = l.id_barrage_source JOIN hydro.Barrage bc ON bc.id_barrage = l.id_barrage_cible;
        SELECT nom AS barrage, CAST(besoin AS DECIMAL(10,1)) AS besoin_restant_mm3, CAST(surplus AS DECIMAL(10,1)) AS surplus_restant_mm3 FROM @etat;
    END;
END;
GO

/* =====================================================================================
   4. PLAN HEBDOMADAIRE DE DESSALEMENT (prévision probabiliste du Transformer)
      Q50 : on produit pour la demande médiane ; Q90 : prudent, la demande ne dépasse la
      prévision qu'un jour sur dix (le surcoût de production achète de la sécurité).
   ===================================================================================== */
CREATE OR ALTER PROCEDURE pilotage.sp_PlanHebdomadaireDessalement
    @id_region INT, @quantile CHAR(3) = 'Q90', @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @d0 DATE = (SELECT MIN(p.date_cible) FROM ia.Prevision p
                        JOIN ia.Entrainement e ON e.id_entrainement = p.id_entrainement AND e.en_production = 1
                        WHERE p.type_prevision = 'CONSO_7J'
                          AND p.date_cible > (SELECT MAX(date_conso) FROM distrib.Consommation_Quotidienne));
    IF @d0 IS NULL THROW 50120, N'Aucune prévision à 7 jours : lancer d''abord l''IA (py -3.11 -m ia.main --taches horizon).', 1;
    IF @quantile NOT IN ('Q50', 'Q90') THROW 50121, N'Quantile attendu : Q50 ou Q90.', 1;

    DECLARE @plan TABLE (jour INT, date_cible DATE, volume_m3 DECIMAL(14,2), cout_dh DECIMAL(16,2));
    DECLARE @i INT = 0, @d DATE, @v DECIMAL(14,2), @c DECIMAL(16,2);
    WHILE @i < 7
    BEGIN
        SET @d = DATEADD(DAY, @i, @d0);
        EXEC pilotage.sp_PlanifierDessalement @id_region = @id_region, @date_cible = @d, @volume_recommande_m3 = @v OUTPUT,
             @cout_estime_dh = @c OUTPUT, @afficher = 0, @source_prevision = 'CONSO_7J', @quantile = @quantile;
        INSERT INTO @plan VALUES (@i + 1, @d, @v, @c);
        SET @i += 1;
    END;

    IF @afficher = 1
    BEGIN
        SELECT p.jour, p.date_cible, x.besoin_m3, p.volume_m3 AS dessalement_m3, p.cout_dh FROM @plan p
        OUTER APPLY (SELECT SUM(CASE WHEN @quantile = 'Q90' THEN pr.borne_haute ELSE pr.valeur END) AS besoin_m3
                     FROM ia.Prevision pr JOIN ia.Entrainement e ON e.id_entrainement = pr.id_entrainement AND e.en_production = 1
                     JOIN distrib.Zone_Consommation z ON z.id_zone = pr.id_objet AND z.id_region = @id_region
                     WHERE pr.type_prevision = 'CONSO_7J' AND pr.date_cible = p.date_cible) x
        ORDER BY p.jour;
        SELECT @quantile AS quantile, SUM(volume_m3) AS dessalement_semaine_m3, SUM(cout_dh) AS cout_semaine_dh FROM @plan;
    END;
END;
GO

/* =====================================================================================
   5. COMPTEURS SUSPECTS (autoencodeur sur les profils mensuels)
   ===================================================================================== */
-- Export : 24 derniers mois de factures. Les colonnes « anomalie_* » servent UNIQUEMENT à l'évaluation.
CREATE OR ALTER PROCEDURE ia.sp_Export_Abonnes
AS
BEGIN
    SET NOCOUNT ON;
    SELECT f.id_abonne, a.type_abonne, a.taille_foyer, a.id_secteur, f.periode, f.conso_m3, f.montant_dh,
           ac.type_anomalie AS anomalie_reelle, ac.debut AS anomalie_debut
    FROM distrib.Facture f
    JOIN distrib.Abonne a ON a.id_abonne = f.id_abonne
    LEFT JOIN distrib.Anomalie_Compteur ac ON ac.id_abonne = f.id_abonne
    WHERE f.periode > DATEADD(MONTH, -24, (SELECT MAX(periode) FROM distrib.Facture))
    ORDER BY f.id_abonne, f.periode;
END;
GO

CREATE OR ALTER PROCEDURE ia.sp_EnregistrerScoresAbonnes
    @json NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    IF ISJSON(@json) = 0 THROW 50105, N'Le lot de scores abonnés n''est pas du JSON valide.', 1;
    MERGE ia.Score_Abonne AS cible
    USING (SELECT j.id_abonne, j.id_entrainement, j.segment, j.anomalie_probable,
                  CAST(j.score AS DECIMAL(12,6)) AS score, CAST(j.seuil AS DECIMAL(12,6)) AS seuil,
                  CAST(j.perte_estimee_dh AS DECIMAL(10,2)) AS perte_estimee_dh
           FROM OPENJSON(@json) WITH (id_abonne INT, score FLOAT, seuil FLOAT, segment TINYINT, anomalie_probable VARCHAR(25),
                                      perte_estimee_dh FLOAT, id_entrainement INT) j) AS src
       ON cible.id_abonne = src.id_abonne AND cible.id_entrainement = src.id_entrainement
    WHEN MATCHED THEN UPDATE SET score = src.score, seuil = src.seuil, segment = src.segment,
                                 anomalie_probable = src.anomalie_probable, perte_estimee_dh = src.perte_estimee_dh
    WHEN NOT MATCHED THEN INSERT (id_abonne, score, seuil, segment, anomalie_probable, perte_estimee_dh, id_entrainement)
                          VALUES (src.id_abonne, src.score, src.seuil, src.segment, src.anomalie_probable, src.perte_estimee_dh, src.id_entrainement);
    SELECT @@ROWCOUNT AS scores_enregistres;
END;
GO

CREATE OR ALTER VIEW ia.vw_SuspectsCompteurs
AS
SELECT sa.id_abonne, a.numero_contrat, a.type_abonne, s.code AS secteur, z.id_region,
       sa.score, sa.seuil, CAST(sa.score / sa.seuil AS DECIMAL(8,2)) AS intensite, sa.segment,
       sa.anomalie_probable, sa.perte_estimee_dh,
       -- d'abord les anomalies dont la forme est identifiée (plus sûres), puis l'enjeu financier
       RANK() OVER (ORDER BY CASE WHEN sa.anomalie_probable = 'ATYPIQUE' THEN 1 ELSE 0 END, sa.perte_estimee_dh DESC) AS rang_priorite
FROM ia.Score_Abonne sa
JOIN ia.Entrainement e ON e.id_entrainement = sa.id_entrainement AND e.en_production = 1
JOIN distrib.Abonne a ON a.id_abonne = sa.id_abonne
JOIN distrib.Secteur_Reseau s ON s.id_secteur = a.id_secteur
JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
WHERE sa.est_suspect = 1;
GO

-- Ouvre les contrôles de compteur les plus rentables (perte estimée décroissante), dans la limite journalière
CREATE OR ALTER PROCEDURE ia.sp_TraiterSuspectsCompteurs
    @date DATE, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @max INT = ref.fn_Param('COMPTEURS_CONTROLES_MAX');
    DECLARE @ouvertes TABLE (id_intervention BIGINT, id_abonne INT, perte DECIMAL(10,2));

    INSERT INTO pilotage.Intervention (type_intervention, priorite, id_region, id_secteur, id_abonne, description, statut)
    OUTPUT inserted.id_intervention, inserted.id_abonne, NULL INTO @ouvertes
    SELECT TOP (@max) 'COMPTEUR', IIF(v.perte_estimee_dh >= 1000, 2, 3), v.id_region, a.id_secteur, v.id_abonne,
           CONCAT(N'Contrôle du compteur ', v.numero_contrat, N' : ',
                  CASE v.anomalie_probable WHEN 'COMPTEUR_BLOQUE' THEN N'consommation quasi nulle depuis plusieurs mois (compteur bloqué ?)'
                                           WHEN 'FUITE_APRES_COMPTEUR' THEN N'hausse brutale et durable (fuite chez l''abonné ?) : prévenir le client'
                                           WHEN 'FRAUDE' THEN N'baisse brutale et durable (branchement illicite ?)'
                                           ELSE N'profil de consommation atypique' END,
                  N'. Perte estimée : ', FORMAT(v.perte_estimee_dh, 'N0', 'fr-FR'), N' DH/an.'), 'Ouverte'
    FROM ia.vw_SuspectsCompteurs v
    JOIN distrib.Abonne a ON a.id_abonne = v.id_abonne
    WHERE NOT EXISTS (SELECT 1 FROM pilotage.Intervention i WHERE i.id_abonne = v.id_abonne AND i.type_intervention = 'COMPTEUR')
    ORDER BY v.rang_priorite;

    IF EXISTS (SELECT 1 FROM @ouvertes)
        INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, message)
        SELECT @date, 'COMPTEUR_SUSPECT', 'Info',
               CONCAT(COUNT(*), N' contrôle(s) de compteur ouvert(s) par l''IA (autoencodeur). Manque à gagner estimé : ',
                      FORMAT(SUM(v.perte_estimee_dh), 'N0', 'fr-FR'), N' DH/an.')
        FROM @ouvertes o JOIN ia.vw_SuspectsCompteurs v ON v.id_abonne = o.id_abonne;

    IF @afficher = 1
        SELECT i.id_intervention, i.priorite, i.description FROM @ouvertes o
        JOIN pilotage.Intervention i ON i.id_intervention = o.id_intervention ORDER BY i.priorite, i.id_intervention;
END;
GO

/* =====================================================================================
   6. SURVEILLANCE DE LA DÉRIVE DES MODÈLES (MLOps)
      Erreur des 14 derniers jours (prévisions confrontées au réel) / erreur mesurée au test.
   ===================================================================================== */
-- Seuil ADAPTATIF : l'erreur glissante des 14 derniers jours est comparée à la DISTRIBUTION des erreurs
-- glissantes passées (95e centile). Une saison naturellement plus difficile ne déclenche donc pas d'alerte.
-- Sans historique suffisant (< 28 fenêtres), repli sur : erreur de test x DERIVE_RATIO_ALERTE.
CREATE OR ALTER VIEW ia.vw_DeriveModeles
AS
WITH jour AS (
    SELECT m.code, e.id_entrainement, e.metriques, p.date_cible,
           AVG(ABS(p.valeur - c.volume_m3) / NULLIF(c.volume_m3, 0)) * 100 AS mape_jour, COUNT(*) AS n
    FROM ia.Prevision p
    JOIN ia.Entrainement e ON e.id_entrainement = p.id_entrainement AND e.en_production = 1
    JOIN ia.Modele m ON m.id_modele = e.id_modele
    JOIN distrib.Consommation_Quotidienne c ON c.id_zone = p.id_objet AND c.date_conso = p.date_cible
    WHERE p.type_prevision IN ('CONSOMMATION', 'CONSO_7J')
    GROUP BY m.code, e.id_entrainement, e.metriques, p.date_cible),
glissant AS (
    SELECT j.*, AVG(mape_jour) OVER (PARTITION BY id_entrainement ORDER BY date_cible ROWS BETWEEN 13 PRECEDING AND CURRENT ROW) AS mape_14j,
           ROW_NUMBER() OVER (PARTITION BY id_entrainement ORDER BY date_cible DESC) AS rang_recent
    FROM jour j),
historique AS (
    SELECT DISTINCT id_entrainement,
           PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY mape_14j) OVER (PARTITION BY id_entrainement) AS p95,
           COUNT(*) OVER (PARTITION BY id_entrainement) AS nb_fenetres
    FROM glissant WHERE rang_recent > 14),
recent AS (
    SELECT g.code, g.id_entrainement, g.metriques, SUM(CASE WHEN g.rang_recent = 1 THEN g.mape_14j ELSE 0 END) AS mape_recente,
           SUM(CASE WHEN g.rang_recent <= 14 THEN g.n ELSE 0 END) AS nb
    FROM glissant g GROUP BY g.code, g.id_entrainement, g.metriques)
SELECT r.code, r.id_entrainement, r.nb AS nb_previsions_verifiees,
       CAST(r.mape_recente AS DECIMAL(8,3)) AS mape_recente_pct,
       CAST(s.seuil AS DECIMAL(8,3)) AS seuil_derive_pct,
       CASE WHEN h.nb_fenetres >= 28 THEN 'P95_HISTORIQUE' ELSE 'TEST_X_RATIO' END AS methode_seuil,
       CAST(r.mape_recente / NULLIF(s.seuil, 0) AS DECIMAL(6,2)) AS ratio,
       -- marge de tolérance (hystérésis) de 10 % au-dessus du 95e centile : 5 % des fenêtres normales le dépassent par construction
       CASE WHEN r.mape_recente > s.seuil * IIF(h.nb_fenetres >= 28, 1.10, 1.0) THEN 'DERIVE'
            WHEN r.mape_recente > s.seuil THEN 'SURVEILLANCE' ELSE 'STABLE' END AS etat
FROM recent r
LEFT JOIN historique h ON h.id_entrainement = r.id_entrainement
CROSS APPLY (SELECT COALESCE(CASE WHEN h.nb_fenetres >= 28 THEN h.p95 END,
                             TRY_CAST(JSON_VALUE(r.metriques, '$.mape_reference_derive') AS FLOAT) * ref.fn_Param('DERIVE_RATIO_ALERTE')) AS seuil) s;
GO

CREATE OR ALTER PROCEDURE ia.sp_SurveillerDerive
    @date DATE, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, message)
    SELECT @date, 'DERIVE_MODELE', 'Attention',
           CONCAT(N'Modèle ', v.code, N' : erreur des 14 derniers jours ', v.mape_recente_pct, N' %, au-delà du seuil de dérive ',
                  v.seuil_derive_pct, N' % (', v.methode_seuil, N'). Ré-entraînement recommandé.')
    FROM ia.vw_DeriveModeles v
    WHERE v.etat = 'DERIVE' AND v.nb_previsions_verifiees >= 20
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a WHERE a.categorie = 'DERIVE_MODELE' AND a.traitee = 0
                      AND a.message LIKE CONCAT(N'Modèle ', v.code, N' :%'));
    IF @afficher = 1 SELECT * FROM ia.vw_DeriveModeles;
END;
GO

/* =====================================================================================
   7. INDICATEURS AVANCÉS + ÉTAPES SUPPLÉMENTAIRES DU TRAITEMENT QUOTIDIEN
   ===================================================================================== */
CREATE OR ALTER PROCEDURE pilotage.sp_CalculerKPI_Avances
    @date DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @k TABLE (code_kpi VARCHAR(40), perimetre VARCHAR(10), valeur DECIMAL(18,4), unite NVARCHAR(20));

    INSERT INTO @k
    SELECT 'ILI_MOYEN', COALESCE(r.code, 'NATIONAL'), AVG(distrib.fn_ILI(s.id_secteur, DATEADD(DAY, -29, @date), @date)), N'-'
    FROM distrib.Secteur_Reseau s
    JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone JOIN ref.Region r ON r.id_region = z.id_region
    GROUP BY GROUPING SETS ((r.code), ());

    INSERT INTO @k SELECT 'SPI_3_MOIS', r.code, hydro.fn_SPI(r.id_region, @date, 3), N'σ' FROM ref.Region r;

    INSERT INTO @k
    SELECT 'COMPTEURS_SUSPECTS', 'NATIONAL', COUNT(*), N'nb' FROM ia.vw_SuspectsCompteurs
    UNION ALL
    SELECT 'PERTES_COMPTEURS_DH', 'NATIONAL', ISNULL(SUM(perte_estimee_dh), 0), N'DH/an' FROM ia.vw_SuspectsCompteurs;

    MERGE pilotage.KPI_Journalier AS cible
    USING @k AS src ON cible.date_kpi = @date AND cible.code_kpi = src.code_kpi AND cible.perimetre = src.perimetre
    WHEN MATCHED THEN UPDATE SET valeur = src.valeur, unite = src.unite
    WHEN NOT MATCHED THEN INSERT (date_kpi, code_kpi, perimetre, valeur, unite) VALUES (@date, src.code_kpi, src.perimetre, src.valeur, src.unite);
END;
GO

DELETE FROM audit.Etape_Traitement WHERE ordre IN (35, 75, 80, 95);
INSERT INTO audit.Etape_Traitement (ordre, libelle, commande) VALUES
(35, N'Transferts inter-bassins (proposition)', N'EXEC pilotage.sp_OptimiserTransferts @date = @d, @executer = 0, @afficher = 0;'),
(75, N'IA : contrôles de compteurs suspects',  N'EXEC ia.sp_TraiterSuspectsCompteurs @date = @d, @afficher = 0;'),
(80, N'IA : surveillance de la dérive',        N'EXEC ia.sp_SurveillerDerive @date = @d, @afficher = 0;'),
(95, N'Indicateurs avancés (ILI, SPI)',        N'EXEC pilotage.sp_CalculerKPI_Avances @date = @d;');
GO

/* ---------- Droits sur les nouveaux objets ---------- */
GRANT EXECUTE ON pilotage.sp_OptimiserTransferts         TO role_decideur_regional;
GRANT EXECUTE ON pilotage.sp_PlanHebdomadaireDessalement TO role_decideur_regional;
GRANT SELECT  ON distrib.vw_BilanEauIWA                  TO role_decideur_regional;
GO
PRINT N'11 — Modules avancés créés (SPI, ILI, transferts, plan hebdomadaire, compteurs, dérive).';
GO

/* #####################################################################################
   PARTIE 2 — VERSION 2.2 : agriculture, mix d'approvisionnement, crues, envasement,
   risque Monte-Carlo, tournées des équipes, énergie et carbone
   ##################################################################################### */

/* =====================================================================================
   8. AGRICULTURE : besoins en eau des cultures (méthode FAO-56)
      Ra  : rayonnement extraterrestre (FAO-56, équations 21 à 25), MJ/m²/jour
      ET0 : Hargreaves-Samani = 0,0023 x (0,408 x Ra) x (Tmoy + 17,8) x racine(Tmax - Tmin), mm/jour
      Besoin net = Kc x ET0 - pluie efficace ; besoin brut = besoin net / efficience du réseau
   ===================================================================================== */
CREATE OR ALTER FUNCTION hydro.fn_RayonnementExtraterrestre (@latitude_deg FLOAT, @date DATE)
RETURNS FLOAT
AS
BEGIN
    DECLARE @j FLOAT = DATEPART(DAYOFYEAR, @date), @phi FLOAT = RADIANS(@latitude_deg);
    DECLARE @dr FLOAT = 1 + 0.033 * COS(2 * PI() * @j / 365),
            @delta FLOAT = 0.409 * SIN(2 * PI() * @j / 365 - 1.39);
    DECLARE @x FLOAT = -TAN(@phi) * TAN(@delta);
    DECLARE @ws FLOAT = ACOS(CASE WHEN @x > 1 THEN 1 WHEN @x < -1 THEN -1 ELSE @x END);   -- jour/nuit polaire
    RETURN 24 * 60 / PI() * 0.0820 * @dr * (@ws * SIN(@phi) * SIN(@delta) + COS(@phi) * COS(@delta) * SIN(@ws));
END;
GO

CREATE OR ALTER FUNCTION hydro.fn_ET0_Hargreaves (@latitude_deg FLOAT, @date DATE, @tmoy FLOAT, @amplitude FLOAT)
RETURNS DECIMAL(6,2)
AS
BEGIN
    IF @tmoy IS NULL OR @amplitude <= 0 RETURN NULL;
    DECLARE @et0 FLOAT = 0.0023 * 0.408 * hydro.fn_RayonnementExtraterrestre(@latitude_deg, @date) * (@tmoy + 17.8) * SQRT(@amplitude);
    RETURN CAST(IIF(@et0 < 0, 0, @et0) AS DECIMAL(6,2));
END;
GO

-- Besoins d'irrigation théoriques d'une période, comparés aux volumes réellement distribués
CREATE OR ALTER FUNCTION distrib.fn_BesoinsIrrigation (@debut DATE, @fin DATE)
RETURNS TABLE
AS
RETURN
(
    WITH meteo AS (
        SELECT s.id_region, p.date_mesure, AVG(p.temperature_c) AS tmoy, AVG(p.pluie_mm) AS pluie, AVG(s.latitude) AS lat
        FROM hydro.Pluviometrie p JOIN hydro.Station_Meteo s ON s.id_station = p.id_station
        WHERE p.date_mesure BETWEEN @debut AND @fin
        GROUP BY s.id_region, p.date_mesure),
    jour AS (
        SELECT z.id_zone, m.date_mesure, e.et0, k.kc,
               IIF(m.pluie * ref.fn_Param('PLUIE_EFFICACE_COEF') - 2 > 0, m.pluie * ref.fn_Param('PLUIE_EFFICACE_COEF') - 2, 0) AS pluie_eff
        FROM distrib.Zone_Consommation z
        JOIN meteo m ON m.id_region = z.id_region
        JOIN ref.Coefficient_Cultural k ON k.culture = z.culture_principale AND k.mois = MONTH(m.date_mesure)
        CROSS APPLY (SELECT hydro.fn_ET0_Hargreaves(m.lat, m.date_mesure, m.tmoy, ref.fn_Param('AMPLITUDE_THERMIQUE_C')) AS et0) e
        WHERE z.type_zone = 'Agricole')
    SELECT z.id_zone, z.nom AS zone, z.culture_principale, z.surface_irriguee_ha, z.efficience_irrigation,
           CAST(AVG(j.et0) AS DECIMAL(6,2))                                                  AS et0_moyen_mm_j,
           CAST(SUM(j.kc * j.et0) AS DECIMAL(10,1))                                          AS evapotranspiration_culture_mm,
           CAST(SUM(j.pluie_eff) AS DECIMAL(10,1))                                           AS pluie_efficace_mm,
           CAST(SUM(IIF(j.kc * j.et0 > j.pluie_eff, j.kc * j.et0 - j.pluie_eff, 0)) AS DECIMAL(10,1)) AS besoin_net_mm,
           CAST(SUM(IIF(j.kc * j.et0 > j.pluie_eff, j.kc * j.et0 - j.pluie_eff, 0)) * 10 * z.surface_irriguee_ha
                / z.efficience_irrigation AS DECIMAL(14,0))                                  AS besoin_brut_m3,
           c.distribue_m3,
           CAST(c.distribue_m3 * 100.0 / NULLIF(SUM(IIF(j.kc * j.et0 > j.pluie_eff, j.kc * j.et0 - j.pluie_eff, 0)) * 10 * z.surface_irriguee_ha
                / z.efficience_irrigation, 0) AS DECIMAL(6,1))                               AS taux_satisfaction_pct,
           CAST(IIF(z.efficience_irrigation < ref.fn_Param('EFFICIENCE_GOUTTE_A_GOUTTE'),
                    SUM(IIF(j.kc * j.et0 > j.pluie_eff, j.kc * j.et0 - j.pluie_eff, 0)) * 10 * z.surface_irriguee_ha
                    * (1 / z.efficience_irrigation - 1 / ref.fn_Param('EFFICIENCE_GOUTTE_A_GOUTTE')), 0) AS DECIMAL(14,0))
                                                                                             AS economie_goutte_a_goutte_m3
    FROM distrib.Zone_Consommation z
    JOIN jour j ON j.id_zone = z.id_zone
    OUTER APPLY (SELECT SUM(volume_m3) AS distribue_m3 FROM distrib.Consommation_Quotidienne cq
                 WHERE cq.id_zone = z.id_zone AND cq.date_conso BETWEEN @debut AND @fin) c
    GROUP BY z.id_zone, z.nom, z.culture_principale, z.surface_irriguee_ha, z.efficience_irrigation, c.distribue_m3
);
GO

/* =====================================================================================
   9. MIX D'APPROVISIONNEMENT AU MOINDRE COÛT (ordre de mérite, contraintes de durabilité)
      Pool 1 (prioritaire) : eau potable et industrie ; pool 2 : irrigation.
      Capacités soutenables : barrage = volume utile / horizon de sécurité ; nappe = recharge
      moyenne (+20 % si la nappe n'est pas surexploitée) ; eaux usées : irrigation seulement.
      Allocation ensembliste : somme cumulée (fenêtre) des capacités triées par coût.
   ===================================================================================== */
-- @afficher : 0 = rien, 1 = détail + synthèse, 2 = détail seul (utilisable par INSERT ... EXEC)
CREATE OR ALTER PROCEDURE pilotage.sp_OptimiserMix
    @id_region INT, @date DATE = NULL, @afficher TINYINT = 1
AS
BEGIN
    SET NOCOUNT ON;
    -- date par défaut : dernier jour où LA RÉGION a des données (une autre région peut avoir un jour d'avance)
    SET @date = ISNULL(@date, (SELECT MAX(c.date_conso) FROM distrib.Consommation_Quotidienne c
                               JOIN distrib.Zone_Consommation z ON z.id_zone = c.id_zone WHERE z.id_region = @id_region));
    DECLARE @dem_pot FLOAT, @dem_irr FLOAT;
    DECLARE @s TABLE (ordre INT IDENTITY(1,1) PRIMARY KEY, source NVARCHAR(80), type_source VARCHAR(15), cout FLOAT, dispo FLOAT,
                      potable BIT, irrigation BIT, alloue_pot FLOAT NOT NULL DEFAULT 0, alloue_irr FLOAT NOT NULL DEFAULT 0);

    SELECT @dem_pot = ISNULL(SUM(CASE WHEN z.type_zone <> 'Agricole' THEN c.volume_m3 ELSE 0 END), 0),
           @dem_irr = ISNULL(SUM(CASE WHEN z.type_zone = 'Agricole' THEN c.volume_m3 ELSE 0 END), 0)
    FROM distrib.Consommation_Quotidienne c JOIN distrib.Zone_Consommation z ON z.id_zone = c.id_zone
    WHERE z.id_region = @id_region AND c.date_conso = @date;

    INSERT INTO @s (source, type_source, cout, dispo, potable, irrigation)
    SELECT N'Barrage ' + b.nom, 'BARRAGE', ref.fn_Param('COUT_BARRAGE_DH_M3'),
           IIF(b.volume_actuel_mm3 - b.capacite_mm3 * ref.fn_Param('TRANCHE_MORTE_PCT') / 100 > 0,
               (b.volume_actuel_mm3 - b.capacite_mm3 * ref.fn_Param('TRANCHE_MORTE_PCT') / 100) * 1000000 / ref.fn_Param('JOURS_SECURITE_BARRAGE'), 0), 1, 1
    FROM hydro.Barrage b WHERE b.id_region = @id_region
    UNION ALL
    SELECT n.nom, 'NAPPE', ref.fn_Param('COUT_NAPPE_DH_M3'),
           r.recharge_jour * IIF(v.etat = 'STABLE', 1.2, 1.0), 1, 1
    FROM hydro.Nappe n
    CROSS APPLY (SELECT AVG(recharge_m3) AS recharge_jour FROM hydro.Mesure_Nappe WHERE id_nappe = n.id_nappe AND date_mesure > DATEADD(DAY, -365, @date)) r
    JOIN hydro.vw_EtatNappes v ON v.id_nappe = n.id_nappe
    WHERE n.id_region = @id_region
    UNION ALL
    SELECT s.nom, 'REUTILISATION', ref.fn_Param('COUT_REUTILISATION_DH_M3'), t.traite * ref.fn_Param('PART_REUTILISABLE'), 0, 1
    FROM assain.Station_Epuration s JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
    CROSS APPLY (SELECT AVG(volume_traite_m3) AS traite FROM assain.Traitement_STEP WHERE id_step = s.id_step AND date_traitement > DATEADD(DAY, -30, @date)) t
    WHERE z.id_region = @id_region
    UNION ALL
    SELECT sd.nom, 'DESSALEMENT', sd.cout_m3_dh, sd.capacite_m3_jour, 1, 1
    FROM mer.Station_Dessalement sd WHERE sd.id_region = @id_region;

    -- Pool 1 : eau potable d'abord (priorité légale), sources les moins chères d'abord
    WITH c AS (SELECT ordre, dispo, SUM(dispo) OVER (ORDER BY cout, ordre ROWS UNBOUNDED PRECEDING) - dispo AS avant FROM @s WHERE potable = 1)
    UPDATE s SET alloue_pot = CASE WHEN c.avant >= @dem_pot THEN 0 WHEN c.avant + c.dispo <= @dem_pot THEN c.dispo ELSE @dem_pot - c.avant END
    FROM @s s JOIN c ON c.ordre = s.ordre;

    -- Pool 2 : irrigation, avec ce qui reste (eaux usées traitées comprises)
    WITH c AS (SELECT ordre, dispo - alloue_pot AS reste, SUM(dispo - alloue_pot) OVER (ORDER BY cout, ordre ROWS UNBOUNDED PRECEDING) - (dispo - alloue_pot) AS avant
               FROM @s WHERE irrigation = 1)
    UPDATE s SET alloue_irr = CASE WHEN c.avant >= @dem_irr THEN 0 WHEN c.avant + c.reste <= @dem_irr THEN c.reste ELSE @dem_irr - c.avant END
    FROM @s s JOIN c ON c.ordre = s.ordre;

    IF @afficher IN (1, 2)
        SELECT source, type_source, CAST(cout AS DECIMAL(6,2)) AS cout_dh_m3, CAST(dispo AS DECIMAL(14,0)) AS disponible_soutenable_m3,
               CAST(alloue_pot AS DECIMAL(14,0)) AS vers_eau_potable_m3, CAST(alloue_irr AS DECIMAL(14,0)) AS vers_irrigation_m3,
               CAST((alloue_pot + alloue_irr) * cout AS DECIMAL(14,0)) AS cout_dh
        FROM @s ORDER BY cout, ordre;

    IF @afficher = 1
        -- comparaison avec le mix réellement utilisé ce jour-là (bilan quotidien)
        SELECT @date AS date_analyse, CAST(@dem_pot AS DECIMAL(14,0)) AS demande_potable_m3, CAST(@dem_irr AS DECIMAL(14,0)) AS demande_irrigation_m3,
               CAST(@dem_pot - SUM(alloue_pot) AS DECIMAL(14,0)) AS deficit_potable_m3,
               CAST(@dem_irr - SUM(alloue_irr) AS DECIMAL(14,0)) AS deficit_irrigation_soutenable_m3,
               CAST(SUM((alloue_pot + alloue_irr) * cout) AS DECIMAL(14,0)) AS cout_optimal_dh,
               CAST(b.fourni_barrages_m3 * ref.fn_Param('COUT_BARRAGE_DH_M3') + b.fourni_nappes_m3 * ref.fn_Param('COUT_NAPPE_DH_M3')
                    + ISNULL(d.cout_dessal, 0) AS DECIMAL(14,0)) AS cout_mix_actuel_dh,
               CASE WHEN @dem_irr - SUM(alloue_irr) > 1 THEN N'La demande d''irrigation dépasse ce que les ressources fournissent durablement : réduire les dotations ou réutiliser davantage'
                    ELSE N'Demande couverte durablement' END AS diagnostic
        FROM @s
        CROSS APPLY pilotage.fn_BilanQuotidien(@date) b
        OUTER APPLY (SELECT SUM(pd.volume_m3 * sd.cout_m3_dh) AS cout_dessal FROM mer.Production_Dessalement pd
                     JOIN mer.Station_Dessalement sd ON sd.id_station_dess = pd.id_station_dess
                     WHERE sd.id_region = @id_region AND pd.date_prod = @date AND pd.statut = 'Realisee') d
        WHERE b.id_region = @id_region
        GROUP BY b.fourni_barrages_m3, b.fourni_nappes_m3, d.cout_dessal;
END;
GO

/* =====================================================================================
   10. CRUES : lâchers préventifs à partir de la prévision HAUTE de l'IA (quantile 90 %)
   ===================================================================================== */
CREATE OR ALTER PROCEDURE pilotage.sp_RecommanderLachersPreventifs
    @date DATE = NULL, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET @date = ISNULL(@date, (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage));
    DECLARE @h INT = ref.fn_Param('HORIZON_CRUE_JOURS'), @seuil FLOAT = ref.fn_Param('SEUIL_REMPLISSAGE_CRUE_PCT');
    DECLARE @r TABLE (id_barrage INT, nom NVARCHAR(100), volume FLOAT, capacite FLOAT, apport_haut FLOAT, source_prevision NVARCHAR(30),
                      projete FLOAT, lacher FLOAT);

    INSERT INTO @r
    SELECT b.id_barrage, b.nom, b.volume_actuel_mm3, b.capacite_mm3,
           COALESCE(p.haut, a.moy3) * @h, IIF(p.haut IS NULL, N'moyenne 3 jours', N'IA (quantile 90 %)'),
           b.volume_actuel_mm3 + COALESCE(p.haut, a.moy3) * @h - ISNULL(a.sorties, 0) * @h, 0
    FROM hydro.Barrage b
    OUTER APPLY (SELECT TOP (1) COALESCE(pr.borne_haute, pr.valeur) AS haut FROM ia.Prevision pr
                 JOIN ia.Entrainement e ON e.id_entrainement = pr.id_entrainement AND e.en_production = 1
                 WHERE pr.type_prevision = 'APPORT_BARRAGE' AND pr.id_objet = b.id_barrage AND pr.date_cible > @date
                 ORDER BY pr.date_cible) p
    OUTER APPLY (SELECT AVG(apport_mm3) AS moy3, AVG(lacher_mm3 + evaporation_mm3) AS sorties
                 FROM (SELECT TOP (3) apport_mm3, lacher_mm3, evaporation_mm3 FROM hydro.Mesure_Barrage
                       WHERE id_barrage = b.id_barrage AND date_mesure <= @date ORDER BY date_mesure DESC) t) a;

    UPDATE @r SET lacher = projete - capacite * (@seuil - 2) / 100.0 WHERE projete > capacite * @seuil / 100.0;

    INSERT INTO pilotage.Alerte (date_concernee, categorie, niveau, id_region, id_barrage, message)
    SELECT @date, 'CRUE', 'Attention', b.id_region, b.id_barrage,
           CONCAT(N'Barrage ', r.nom, N' : remplissage projeté à ', CAST(r.projete * 100 / r.capacite AS DECIMAL(5,1)), N' % dans ', @h,
                  N' jours (', r.source_prevision, N'). Lâcher préventif recommandé : ', CAST(r.lacher AS DECIMAL(8,2)), N' Mm³ avant l''arrivée de la crue.')
    FROM @r r JOIN hydro.Barrage b ON b.id_barrage = r.id_barrage
    WHERE r.lacher > 0
      AND NOT EXISTS (SELECT 1 FROM pilotage.Alerte a WHERE a.id_barrage = r.id_barrage AND a.categorie = 'CRUE' AND a.date_concernee = @date);

    IF @afficher = 1
        SELECT nom AS barrage, CAST(volume * 100 / capacite AS DECIMAL(5,1)) AS taux_actuel_pct, CAST(apport_haut AS DECIMAL(10,3)) AS apports_prevus_mm3,
               source_prevision, CAST(projete * 100 / capacite AS DECIMAL(6,1)) AS taux_projete_pct, CAST(lacher AS DECIMAL(10,2)) AS lacher_preventif_mm3
        FROM @r ORDER BY projete / capacite DESC;
END;
GO

/* =====================================================================================
   11. ENVASEMENT : capacité perdue et projetée (≈ 0,5 % de la capacité par an au Maroc)
   ===================================================================================== */
CREATE OR ALTER VIEW hydro.vw_Envasement
AS
SELECT b.id_barrage, b.nom AS barrage, b.annee_mise_service, b.capacite_initiale_mm3, b.capacite_mm3 AS capacite_actuelle_mm3,
       CAST(b.capacite_initiale_mm3 - b.capacite_mm3 AS DECIMAL(10,1)) AS capacite_perdue_mm3,
       CAST((1 - POWER(b.capacite_mm3 / b.capacite_initiale_mm3, 1.0 / NULLIF(YEAR(GETDATE()) - b.annee_mise_service, 0))) * 100 AS DECIMAL(5,3)) AS taux_observe_pct_an,
       t.taux AS taux_projection_pct_an,
       CAST(b.capacite_mm3 * POWER(1 - t.taux / 100.0, 20) AS DECIMAL(10,1)) AS capacite_dans_20_ans_mm3,
       CAST(b.capacite_mm3 * (1 - POWER(1 - t.taux / 100.0, 20)) AS DECIMAL(10,1)) AS perte_20_ans_mm3,
       CAST(LOG(0.5 * b.capacite_initiale_mm3 / b.capacite_mm3) / LOG(1 - t.taux / 100.0) AS DECIMAL(6,0)) AS annees_avant_moitie_capacite
FROM hydro.Barrage b
CROSS APPLY (SELECT COALESCE(b.taux_envasement_pct_an, ref.fn_Param('TAUX_ENVASEMENT_NATIONAL_PCT')) AS taux) t
WHERE b.capacite_initiale_mm3 IS NOT NULL;
GO

/* =====================================================================================
   12. RISQUE DE SÉCHERESSE PAR MONTE-CARLO
      N simulations de l'avenir (météo aléatoire), chacune dans une transaction ANNULÉE.
      Résultat : probabilité de passer sous le seuil critique et percentiles du remplissage.
   ===================================================================================== */
CREATE OR ALTER PROCEDURE pilotage.sp_MonteCarloSecheresse
    @nom NVARCHAR(100), @nb_tirages INT = 10, @nb_jours INT = 180, @facteur_pluie DECIMAL(4,2) = 1.0,
    @delta_temp DECIMAL(4,1) = 0, @id_scenario INT = NULL OUTPUT, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT > 0 THROW 50113, N'Une simulation Monte-Carlo doit être lancée hors transaction.', 1;
    IF @nb_tirages NOT BETWEEN 2 AND 50 THROW 50114, N'Nombre de tirages : entre 2 et 50.', 1;
    IF @nb_jours NOT BETWEEN 7 AND 365 THROW 50115, N'Horizon : entre 7 et 365 jours.', 1;

    DECLARE @debut DATE = DATEADD(DAY, 1, (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage)), @t0 DATETIME2(3) = SYSDATETIME(), @k INT = 1;
    DECLARE @tirages TABLE (tirage INT, id_barrage INT, taux_final FLOAT, jours_crit INT);

    WHILE @k <= @nb_tirages
    BEGIN
        BEGIN TRY
            BEGIN TRANSACTION;
            EXEC pilotage.sp_SimulerDonnees @date_debut = @debut, @nb_jours = @nb_jours, @facteur_pluie = @facteur_pluie,
                                            @delta_temp = @delta_temp, @hydrologie_seule = 1;
            INSERT INTO @tirages
            SELECT @k, b.id_barrage, b.volume_actuel_mm3 * 100.0 / b.capacite_mm3,
                   (SELECT COUNT(*) FROM hydro.Mesure_Barrage m WHERE m.id_barrage = b.id_barrage AND m.date_mesure >= @debut
                      AND m.volume_mm3 * 100.0 / b.capacite_mm3 < b.seuil_critique_pct)
            FROM hydro.Barrage b;
            ROLLBACK TRANSACTION;                    -- chaque tirage repart de l'état réel
        END TRY
        BEGIN CATCH
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
            EXEC audit.sp_LogErreur @contexte = N'pilotage.sp_MonteCarloSecheresse';
            THROW;
        END CATCH;
        SET @k += 1;
    END;

    INSERT INTO pilotage.Scenario (nom, parametres, duree_ms)
    VALUES (@nom, (SELECT 'MONTE_CARLO' AS methode, @nb_tirages AS nb_tirages, @nb_jours AS nb_jours, @facteur_pluie AS facteur_pluie,
                          @delta_temp AS delta_temp_c, @debut AS date_debut FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            DATEDIFF(MILLISECOND, @t0, SYSDATETIME()));
    SET @id_scenario = SCOPE_IDENTITY();

    INSERT INTO pilotage.Scenario_MonteCarlo (id_scenario, id_barrage, nb_tirages, prob_sous_critique_pct, taux_final_p10, taux_final_p50, taux_final_p90, jours_critiques_moyens)
    SELECT DISTINCT @id_scenario, id_barrage, @nb_tirages,
           CAST(100.0 * SUM(IIF(jours_crit > 0, 1, 0)) OVER (PARTITION BY id_barrage) / @nb_tirages AS DECIMAL(5,1)),
           CAST(PERCENTILE_CONT(0.1) WITHIN GROUP (ORDER BY taux_final) OVER (PARTITION BY id_barrage) AS DECIMAL(5,2)),
           CAST(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY taux_final) OVER (PARTITION BY id_barrage) AS DECIMAL(5,2)),
           CAST(PERCENTILE_CONT(0.9) WITHIN GROUP (ORDER BY taux_final) OVER (PARTITION BY id_barrage) AS DECIMAL(5,2)),
           CAST(AVG(1.0 * jours_crit) OVER (PARTITION BY id_barrage) AS DECIMAL(7,1))
    FROM @tirages;

    IF @afficher = 1
        SELECT b.nom AS barrage, mc.nb_tirages, mc.prob_sous_critique_pct, mc.taux_final_p10, mc.taux_final_p50, mc.taux_final_p90, mc.jours_critiques_moyens
        FROM pilotage.Scenario_MonteCarlo mc JOIN hydro.Barrage b ON b.id_barrage = mc.id_barrage
        WHERE mc.id_scenario = @id_scenario ORDER BY mc.prob_sous_critique_pct DESC;
END;
GO

/* =====================================================================================
   13. TOURNÉES DES ÉQUIPES : quelles interventions faire aujourd'hui ?
      Heuristique « premier ajustement » (first-fit, rangement en boîtes) : interventions triées
      par priorité puis valeur par heure ; chacune va à la première équipe de sa région qui a
      encore assez d'heures ; une intervention trop longue est sautée, une plus courte peut passer.
   ===================================================================================== */
CREATE OR ALTER PROCEDURE pilotage.sp_PlanifierTournees
    @date DATE = NULL, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET @date = ISNULL(@date, CAST(GETDATE() AS DATE));
    DELETE FROM pilotage.Affectation WHERE date_affectation = @date;
    DECLARE @reste TABLE (id_equipe INT PRIMARY KEY, id_region INT, heures FLOAT, nb INT NOT NULL DEFAULT 0);
    DECLARE @cand TABLE (rang INT IDENTITY(1,1) PRIMARY KEY, id_intervention BIGINT, id_region INT, heures FLOAT, valeur FLOAT);
    DECLARE @r INT = 1, @n INT, @id BIGINT, @reg INT, @h FLOAT, @v FLOAT, @eq INT;
    INSERT INTO @reste (id_equipe, id_region, heures) SELECT id_equipe, id_region, heures_jour FROM pilotage.Equipe;

    WITH candidats AS (
        SELECT i.id_intervention, i.id_region, i.priorite,
               CASE i.type_intervention WHEN 'FUITE' THEN ref.fn_Param('DUREE_FUITE_H') WHEN 'QUALITE' THEN ref.fn_Param('DUREE_QUALITE_H')
                                        WHEN 'COMPTEUR' THEN ref.fn_Param('DUREE_COMPTEUR_H') ELSE ref.fn_Param('DUREE_MAINTENANCE_H') END AS heures,
               CASE i.type_intervention
                    WHEN 'QUALITE'  THEN ref.fn_Param('VALEUR_SANITAIRE_DH')
                    WHEN 'FUITE'    THEN ISNULL(i.volume_perdu_estime_m3, 0) * ref.fn_Param('COUT_PRODUCTION_M3_DH')
                    WHEN 'COMPTEUR' THEN ISNULL(sa.perte_estimee_dh, 0)
                    ELSE 1000 END AS valeur
        FROM pilotage.Intervention i
        OUTER APPLY (SELECT TOP (1) s.perte_estimee_dh FROM ia.Score_Abonne s WHERE s.id_abonne = i.id_abonne ORDER BY s.id_score DESC) sa
        WHERE i.statut <> 'Cloturee')
    INSERT INTO @cand (id_intervention, id_region, heures, valeur)
    SELECT id_intervention, id_region, heures, valeur FROM candidats
    ORDER BY id_region, priorite, valeur / heures DESC, id_intervention;      -- l'IDENTITY suit cet ordre

    SET @n = (SELECT COUNT(*) FROM @cand);
    WHILE @r <= @n
    BEGIN
        SELECT @id = id_intervention, @reg = id_region, @h = heures, @v = valeur FROM @cand WHERE rang = @r;
        SET @eq = (SELECT TOP (1) id_equipe FROM @reste WHERE id_region = @reg AND heures >= @h ORDER BY id_equipe);
        IF @eq IS NOT NULL
        BEGIN
            UPDATE @reste SET heures = heures - @h, nb = nb + 1 WHERE id_equipe = @eq;
            INSERT INTO pilotage.Affectation (date_affectation, id_intervention, id_equipe, ordre_passage, heures, valeur_dh)
            SELECT @date, @id, @eq, nb, @h, @v FROM @reste WHERE id_equipe = @eq;
        END;
        SET @r += 1;
    END;

    IF @afficher = 1
    BEGIN
        SELECT eq.nom AS equipe, a.ordre_passage, i.type_intervention, i.priorite, ISNULL(s.code, ISNULL(p.code, N'abonné ' + CAST(i.id_abonne AS NVARCHAR(10)))) AS lieu,
               a.heures, CAST(a.valeur_dh AS DECIMAL(12,0)) AS valeur_dh
        FROM pilotage.Affectation a JOIN pilotage.Equipe eq ON eq.id_equipe = a.id_equipe
        JOIN pilotage.Intervention i ON i.id_intervention = a.id_intervention
        LEFT JOIN distrib.Secteur_Reseau s ON s.id_secteur = i.id_secteur LEFT JOIN qualite.Point_Controle p ON p.id_point = i.id_point
        WHERE a.date_affectation = @date ORDER BY eq.nom, a.ordre_passage;

        SELECT r.nom AS region, COUNT(a.id_affectation) AS interventions_planifiees,
               (SELECT COUNT(*) FROM pilotage.Intervention i2 WHERE i2.id_region = r.id_region AND i2.statut <> 'Cloturee') AS interventions_ouvertes,
               CAST(SUM(a.heures) AS DECIMAL(6,1)) AS heures_utilisees, (SELECT SUM(heures_jour) FROM pilotage.Equipe e2 WHERE e2.id_region = r.id_region) AS heures_disponibles
        FROM ref.Region r
        LEFT JOIN pilotage.Equipe e ON e.id_region = r.id_region
        LEFT JOIN pilotage.Affectation a ON a.id_equipe = e.id_equipe AND a.date_affectation = @date
        GROUP BY r.id_region, r.nom;
    END;
END;
GO

/* =====================================================================================
   14. ÉNERGIE ET CARBONE de l'approvisionnement (30 derniers jours, facteurs indicatifs)
   ===================================================================================== */
CREATE OR ALTER VIEW pilotage.vw_EnergieCarbone
AS
WITH b AS (SELECT MAX(date_prod) AS fin FROM mer.Production_Dessalement WHERE statut = 'Realisee')
SELECT N'Dessalement' AS filiere, sd.nom AS ouvrage, r.code AS region,
       SUM(pd.volume_m3) AS volume_m3, sd.energie_kwh_m3,
       CAST(SUM(pd.volume_m3) * sd.energie_kwh_m3 AS DECIMAL(16,0)) AS energie_kwh, sd.part_renouvelable_pct,
       CAST(SUM(pd.volume_m3) * sd.energie_kwh_m3 * (1 - sd.part_renouvelable_pct / 100.0) * ref.fn_Param('FACTEUR_CO2_KG_KWH') / 1000 AS DECIMAL(12,1)) AS co2_tonnes,
       CAST(sd.energie_kwh_m3 * (1 - sd.part_renouvelable_pct / 100.0) * ref.fn_Param('FACTEUR_CO2_KG_KWH') AS DECIMAL(6,3)) AS kg_co2_par_m3
FROM mer.Production_Dessalement pd JOIN mer.Station_Dessalement sd ON sd.id_station_dess = pd.id_station_dess
JOIN ref.Region r ON r.id_region = sd.id_region CROSS JOIN b
WHERE pd.statut = 'Realisee' AND pd.date_prod > DATEADD(DAY, -30, b.fin)
GROUP BY sd.nom, r.code, sd.energie_kwh_m3, sd.part_renouvelable_pct
UNION ALL
SELECT N'Nappes (pompage)', n.nom, r.code, SUM(m.prelevement_m3), ref.fn_Param('ENERGIE_NAPPE_KWH_M3'),
       CAST(SUM(m.prelevement_m3) * ref.fn_Param('ENERGIE_NAPPE_KWH_M3') AS DECIMAL(16,0)), 0,
       CAST(SUM(m.prelevement_m3) * ref.fn_Param('ENERGIE_NAPPE_KWH_M3') * ref.fn_Param('FACTEUR_CO2_KG_KWH') / 1000 AS DECIMAL(12,1)),
       CAST(ref.fn_Param('ENERGIE_NAPPE_KWH_M3') * ref.fn_Param('FACTEUR_CO2_KG_KWH') AS DECIMAL(6,3))
FROM hydro.Mesure_Nappe m JOIN hydro.Nappe n ON n.id_nappe = m.id_nappe JOIN ref.Region r ON r.id_region = n.id_region CROSS JOIN b
WHERE m.date_mesure > DATEADD(DAY, -30, b.fin)
GROUP BY n.nom, r.code
UNION ALL
SELECT N'Barrages (traitement, transport)', bg.nom, r.code, SUM(mb.lacher_mm3) * 1000000, ref.fn_Param('ENERGIE_BARRAGE_KWH_M3'),
       CAST(SUM(mb.lacher_mm3) * 1000000 * ref.fn_Param('ENERGIE_BARRAGE_KWH_M3') AS DECIMAL(16,0)), 0,
       CAST(SUM(mb.lacher_mm3) * 1000000 * ref.fn_Param('ENERGIE_BARRAGE_KWH_M3') * ref.fn_Param('FACTEUR_CO2_KG_KWH') / 1000 AS DECIMAL(12,1)),
       CAST(ref.fn_Param('ENERGIE_BARRAGE_KWH_M3') * ref.fn_Param('FACTEUR_CO2_KG_KWH') AS DECIMAL(6,3))
FROM hydro.Mesure_Barrage mb JOIN hydro.Barrage bg ON bg.id_barrage = mb.id_barrage JOIN ref.Region r ON r.id_region = bg.id_region CROSS JOIN b
WHERE mb.date_mesure > DATEADD(DAY, -30, b.fin)
GROUP BY bg.nom, r.code;
GO

/* ---------- Étapes supplémentaires du traitement quotidien et droits ---------- */
DELETE FROM audit.Etape_Traitement WHERE ordre IN (85, 90);
INSERT INTO audit.Etape_Traitement (ordre, libelle, commande) VALUES
(85, N'Crues : lâchers préventifs (prévision haute de l''IA)', N'EXEC pilotage.sp_RecommanderLachersPreventifs @date = @d, @afficher = 0;'),
(90, N'Tournées des équipes du jour',                         N'DECLARE @j DATE = DATEADD(DAY, 1, @d); EXEC pilotage.sp_PlanifierTournees @date = @j, @afficher = 0;');
GO
GRANT EXECUTE ON pilotage.sp_OptimiserMix                  TO role_decideur_regional;
GRANT EXECUTE ON pilotage.sp_RecommanderLachersPreventifs  TO role_decideur_regional;
GRANT EXECUTE ON pilotage.sp_MonteCarloSecheresse          TO role_decideur_regional;
GRANT EXECUTE ON pilotage.sp_PlanifierTournees             TO role_decideur_regional, role_operateur;
GO
PRINT N'11 (partie 2) — Agriculture FAO-56, mix au moindre coût, crues, envasement, Monte-Carlo, tournées, carbone.';
GO

/* #####################################################################################
   PARTIE 3 — VERSION 2.3 : tables de GRAPHE, notifications (file d'attente), outils DBA
   ##################################################################################### */

/* =====================================================================================
   15. TABLES DE GRAPHE SQL Server (NODE / EDGE, MATCH, SHORTEST_PATH)
      Même réseau que distrib.Ouvrage / Liaison_Hydraulique, interrogé en langage de graphe :
      comparaison avec la CTE récursive de distrib.fn_OuvragesImpactes.
   ===================================================================================== */
IF OBJECT_ID(N'distrib.Alimente') IS NOT NULL DROP TABLE distrib.Alimente;
IF OBJECT_ID(N'distrib.NoeudHydraulique') IS NOT NULL DROP TABLE distrib.NoeudHydraulique;
CREATE TABLE distrib.NoeudHydraulique (
    id_ouvrage    INT NOT NULL CONSTRAINT PK_NoeudHydraulique PRIMARY KEY,
    code          VARCHAR(20) NOT NULL,
    nom           NVARCHAR(120) NOT NULL,
    type_ouvrage  VARCHAR(20) NOT NULL,
    population    INT NULL
) AS NODE;
CREATE TABLE distrib.Alimente (
    capacite_m3_jour DECIMAL(12,2) NULL,
    CONSTRAINT EC_Alimente CONNECTION (distrib.NoeudHydraulique TO distrib.NoeudHydraulique)
) AS EDGE;
GO

CREATE OR ALTER PROCEDURE distrib.sp_SynchroniserGraphe
AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM distrib.Alimente;
    DELETE FROM distrib.NoeudHydraulique;
    INSERT INTO distrib.NoeudHydraulique (id_ouvrage, code, nom, type_ouvrage, population)
    SELECT id_ouvrage, code, nom, type_ouvrage, population_desservie FROM distrib.Ouvrage WHERE en_service = 1;
    INSERT INTO distrib.Alimente ($from_id, $to_id, capacite_m3_jour)
    SELECT a.$node_id, b.$node_id, l.capacite_m3_jour
    FROM distrib.Liaison_Hydraulique l
    JOIN distrib.NoeudHydraulique a ON a.id_ouvrage = l.id_amont
    JOIN distrib.NoeudHydraulique b ON b.id_ouvrage = l.id_aval;
END;
GO
EXEC distrib.sp_SynchroniserGraphe;
GO

-- Tous les ouvrages atteignables depuis un ouvrage, avec le plus court chemin (SHORTEST_PATH).
-- Remarque : SQL Server interdit les MATCH récursifs dans une fonction table -> procédures.
CREATE OR ALTER PROCEDURE distrib.sp_CheminsDepuis
    @code VARCHAR(20)
AS
BEGIN
    SET NOCOUNT ON;
    SELECT depart.code AS depart,
           LAST_VALUE(n.code) WITHIN GROUP (GRAPH PATH)           AS arrivee,
           LAST_VALUE(n.type_ouvrage) WITHIN GROUP (GRAPH PATH)   AS type_arrivee,
           LAST_VALUE(n.population) WITHIN GROUP (GRAPH PATH)     AS population_arrivee,
           COUNT(n.code) WITHIN GROUP (GRAPH PATH)                AS nb_sauts,
           STRING_AGG(n.code, ' > ') WITHIN GROUP (GRAPH PATH)    AS chemin
    FROM distrib.NoeudHydraulique AS depart,
         distrib.Alimente FOR PATH AS e,
         distrib.NoeudHydraulique FOR PATH AS n
    WHERE MATCH(SHORTEST_PATH(depart(-(e)->n)+))
      AND depart.code = @code;
END;
GO

-- D'où vient l'eau de chaque secteur ? (toutes les sources qui l'atteignent)
CREATE OR ALTER PROCEDURE distrib.sp_ProvenanceSecteurs
    @secteur VARCHAR(20) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    WITH chemins AS (
        SELECT depart.code AS source, depart.type_ouvrage AS type_source,
               LAST_VALUE(n.code) WITHIN GROUP (GRAPH PATH)         AS arrivee,
               LAST_VALUE(n.type_ouvrage) WITHIN GROUP (GRAPH PATH) AS type_arrivee,
               COUNT(n.code) WITHIN GROUP (GRAPH PATH)              AS nb_sauts,
               STRING_AGG(n.code, ' > ') WITHIN GROUP (GRAPH PATH)  AS chemin
        FROM distrib.NoeudHydraulique AS depart,
             distrib.Alimente FOR PATH AS e,
             distrib.NoeudHydraulique FOR PATH AS n
        WHERE MATCH(SHORTEST_PATH(depart(-(e)->n)+))
          AND depart.type_ouvrage IN ('BARRAGE', 'NAPPE', 'DESSALEMENT'))
    SELECT arrivee AS secteur, source, type_source, nb_sauts, chemin
    FROM chemins
    WHERE type_arrivee = 'SECTEUR' AND (@secteur IS NULL OR arrivee = @secteur)
    ORDER BY arrivee, nb_sauts, source;
END;
GO

/* =====================================================================================
   16. NOTIFICATIONS : abonnements + file d'attente (« outbox »)
      Un trigger remplit la file à chaque alerte ; un processus d'envoi (simulé ici) la vide
      par lots avec UPDLOCK + READPAST : plusieurs envoyeurs en parallèle ne prennent jamais
      la même notification et ne se bloquent pas mutuellement.
   ===================================================================================== */
IF OBJECT_ID(N'pilotage.Notification') IS NOT NULL DROP TABLE pilotage.Notification;
IF OBJECT_ID(N'pilotage.Abonnement_Alerte') IS NOT NULL DROP TABLE pilotage.Abonnement_Alerte;
CREATE TABLE pilotage.Abonnement_Alerte (
    id_abonnement  INT IDENTITY(1,1) CONSTRAINT PK_Abonnement_Alerte PRIMARY KEY,
    destinataire   NVARCHAR(120) NOT NULL,
    canal          VARCHAR(16) NOT NULL CONSTRAINT CK_AbA_Canal CHECK (canal IN ('SMS','EMAIL','TABLEAU_DE_BORD')),
    id_region      INT NULL CONSTRAINT FK_AbA_Region REFERENCES ref.Region(id_region),     -- NULL : toutes les régions
    categorie      VARCHAR(30) NULL,                                                       -- NULL : toutes les catégories
    niveau_min     VARCHAR(10) NOT NULL CONSTRAINT CK_AbA_Niveau CHECK (niveau_min IN ('Info','Attention','Critique')),
    actif          BIT NOT NULL CONSTRAINT DF_AbA_Actif DEFAULT 1
);
CREATE TABLE pilotage.Notification (
    id_notification  BIGINT IDENTITY(1,1) CONSTRAINT PK_Notification PRIMARY KEY,
    id_alerte        BIGINT NOT NULL CONSTRAINT FK_Notif_Alerte REFERENCES pilotage.Alerte(id_alerte),
    id_abonnement    INT NOT NULL CONSTRAINT FK_Notif_Abonnement REFERENCES pilotage.Abonnement_Alerte(id_abonnement),
    statut           VARCHAR(10) NOT NULL CONSTRAINT DF_Notif_Statut DEFAULT 'A_ENVOYER'
                     CONSTRAINT CK_Notif_Statut CHECK (statut IN ('A_ENVOYER','ENVOYEE','ECHEC')),
    tentatives       TINYINT NOT NULL CONSTRAINT DF_Notif_Tentatives DEFAULT 0,
    date_creation    DATETIME2(0) NOT NULL CONSTRAINT DF_Notif_Creation DEFAULT SYSDATETIME(),
    date_envoi       DATETIME2(0) NULL,
    CONSTRAINT UQ_Notification UNIQUE (id_alerte, id_abonnement)
);
CREATE INDEX IX_Notification_File ON pilotage.Notification (statut, id_notification) WHERE statut = 'A_ENVOYER';   -- index filtré de la file
GO

INSERT INTO pilotage.Abonnement_Alerte (destinataire, canal, id_region, categorie, niveau_min)
SELECT v.dest, v.canal, r.id_region, v.cat, v.niveau
FROM (VALUES (N'Direction générale',              'EMAIL',           NULL,  NULL,              'Critique'),
             (N'Astreinte Souss-Massa',           'SMS',             'SMA', NULL,              'Attention'),
             (N'Exploitation réseau Casablanca',  'SMS',             'CAS', 'FUITE_SUSPECTEE', 'Attention'),
             (N'Laboratoire régional Casablanca', 'EMAIL',           'CAS', 'QUALITE',         'Attention'),
             (N'Salle de supervision',            'TABLEAU_DE_BORD', NULL,  NULL,              'Info')) v(dest, canal, code, cat, niveau)
LEFT JOIN ref.Region r ON r.code = v.code;
GO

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
      ON ab.actif = 1
     AND (ab.id_region IS NULL OR ab.id_region = i.id_region)
     AND (ab.categorie IS NULL OR ab.categorie = i.categorie)
     AND CASE i.niveau WHEN 'Critique' THEN 3 WHEN 'Attention' THEN 2 ELSE 1 END
         >= CASE ab.niveau_min WHEN 'Critique' THEN 3 WHEN 'Attention' THEN 2 ELSE 1 END;
END;
GO

-- Envoi par lots (simulé) : en production, un service externe appellerait cette procédure
CREATE OR ALTER PROCEDURE pilotage.sp_EnvoyerNotifications
    @taille_lot INT = 100, @afficher BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @envoyees TABLE (id_notification BIGINT, id_alerte BIGINT, id_abonnement INT);
    WITH lot AS (
        SELECT TOP (@taille_lot) * FROM pilotage.Notification WITH (UPDLOCK, READPAST, ROWLOCK)
        WHERE statut = 'A_ENVOYER' ORDER BY id_notification)
    UPDATE lot SET statut = 'ENVOYEE', tentatives = tentatives + 1, date_envoi = SYSDATETIME()
    OUTPUT inserted.id_notification, inserted.id_alerte, inserted.id_abonnement INTO @envoyees;

    IF @afficher = 1
        SELECT ab.canal, ab.destinataire, a.niveau, a.categorie, LEFT(a.message, 120) AS message
        FROM @envoyees e JOIN pilotage.Abonnement_Alerte ab ON ab.id_abonnement = e.id_abonnement
        JOIN pilotage.Alerte a ON a.id_alerte = e.id_alerte
        ORDER BY CASE a.niveau WHEN 'Critique' THEN 1 WHEN 'Attention' THEN 2 ELSE 3 END, ab.canal;
END;
GO

/* =====================================================================================
   17. OUTILS D'ADMINISTRATION (DBA) : Query Store, performance, sauvegarde, intégrité
   ===================================================================================== */
ALTER DATABASE CURRENT SET QUERY_STORE = ON (OPERATION_MODE = READ_WRITE, QUERY_CAPTURE_MODE = AUTO);
GO

CREATE OR ALTER PROCEDURE audit.sp_RapportPerformance
AS
BEGIN
    SET NOCOUNT ON;
    -- 1) les tables les plus volumineuses
    SELECT TOP (10) SCHEMA_NAME(t.schema_id) + '.' + t.name AS table_nom, SUM(p.row_count) AS lignes,
           CAST(SUM(p.reserved_page_count) * 8 / 1024.0 AS DECIMAL(10,1)) AS taille_mo
    FROM sys.dm_db_partition_stats p JOIN sys.tables t ON t.object_id = p.object_id
    WHERE p.index_id IN (0, 1)
    GROUP BY t.schema_id, t.name ORDER BY SUM(p.reserved_page_count) DESC;

    -- 2) index non clusterisés jamais lus depuis le démarrage (coût d'écriture sans bénéfice)
    SELECT SCHEMA_NAME(t.schema_id) + '.' + t.name AS table_nom, i.name AS index_nom,
           ISNULL(u.user_seeks + u.user_scans + u.user_lookups, 0) AS lectures, ISNULL(u.user_updates, 0) AS ecritures
    FROM sys.indexes i JOIN sys.tables t ON t.object_id = i.object_id
    LEFT JOIN sys.dm_db_index_usage_stats u ON u.object_id = i.object_id AND u.index_id = i.index_id AND u.database_id = DB_ID()
    WHERE i.type_desc = 'NONCLUSTERED' AND i.is_primary_key = 0 AND i.is_unique_constraint = 0
    ORDER BY lectures, ecritures DESC;

    -- 3) index manquants suggérés par l'optimiseur
    SELECT TOP (10) d.statement AS table_nom, d.equality_columns, d.inequality_columns, d.included_columns,
           CAST(s.avg_user_impact AS DECIMAL(5,1)) AS gain_estime_pct, s.user_seeks AS recherches
    FROM sys.dm_db_missing_index_details d
    JOIN sys.dm_db_missing_index_groups g ON g.index_handle = d.index_handle
    JOIN sys.dm_db_missing_index_group_stats s ON s.group_handle = g.index_group_handle
    WHERE d.database_id = DB_ID()
    ORDER BY s.avg_user_impact * s.user_seeks DESC;

    -- 4) requêtes les plus coûteuses (Query Store)
    SELECT TOP (10) OBJECT_SCHEMA_NAME(q.object_id) + '.' + OBJECT_NAME(q.object_id) AS module,
           SUM(rs.count_executions) AS executions,
           CAST(SUM(rs.avg_duration * rs.count_executions) / 1000.0 AS DECIMAL(14,1)) AS duree_totale_ms,
           LEFT(qt.query_sql_text, 150) AS requete
    FROM sys.query_store_query q
    JOIN sys.query_store_query_text qt ON qt.query_text_id = q.query_text_id
    JOIN sys.query_store_plan p ON p.query_id = q.query_id
    JOIN sys.query_store_runtime_stats rs ON rs.plan_id = p.plan_id
    GROUP BY q.object_id, qt.query_sql_text
    ORDER BY SUM(rs.avg_duration * rs.count_executions) DESC;
END;
GO

-- Sauvegarde complète « copy-only » avec somme de contrôle, puis vérification du fichier
CREATE OR ALTER PROCEDURE audit.sp_Sauvegarder
    @dossier NVARCHAR(200) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @dossier = COALESCE(@dossier, CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(200)));
    DECLARE @fichier NVARCHAR(400) = CONCAT(@dossier, N'\GestionEau_', FORMAT(SYSDATETIME(), 'yyyyMMdd_HHmmss'), N'.bak');
    BACKUP DATABASE GestionEau TO DISK = @fichier WITH COPY_ONLY, CHECKSUM, INIT, NAME = N'SIGIE - sauvegarde complète';
    RESTORE VERIFYONLY FROM DISK = @fichier WITH CHECKSUM;
    INSERT INTO audit.Journal_Operation (operation, details) VALUES ('SAUVEGARDE', LEFT(CONCAT(N'Sauvegarde vérifiée : ', @fichier), 500));
    SELECT TOP (1) @fichier AS fichier, CAST(backup_size / 1048576.0 AS DECIMAL(10,1)) AS taille_mo, backup_finish_date AS terminee_le,
           has_backup_checksums AS avec_checksum
    FROM msdb.dbo.backupset WHERE database_name = N'GestionEau' ORDER BY backup_set_id DESC;
END;
GO

CREATE OR ALTER PROCEDURE audit.sp_VerifierIntegrite
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(3) = SYSDATETIME();
    DBCC CHECKDB (N'GestionEau') WITH NO_INFOMSGS;            -- lève une erreur en cas de corruption
    INSERT INTO audit.Journal_Operation (operation, details)
    VALUES ('CONTROLE_INTEGRITE', CONCAT(N'DBCC CHECKDB sans erreur en ', DATEDIFF(MILLISECOND, @t0, SYSDATETIME()), N' ms'));
    SELECT N'Base cohérente' AS resultat, DATEDIFF(MILLISECOND, @t0, SYSDATETIME()) AS duree_ms;
END;
GO

DELETE FROM audit.Etape_Traitement WHERE ordre = 99;
INSERT INTO audit.Etape_Traitement (ordre, libelle, commande)
VALUES (99, N'Envoi des notifications', N'EXEC pilotage.sp_EnvoyerNotifications @taille_lot = 500, @afficher = 0;');
GO
GRANT EXECUTE ON distrib.sp_ProvenanceSecteurs TO role_decideur_regional;
GO
PRINT N'11 (partie 3) — Tables de graphe, notifications, outils DBA.';
GO

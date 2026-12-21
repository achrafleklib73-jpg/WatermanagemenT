/* =====================================================================================
   SIGIE — Fichier 03 : fonctions
   Notions : fonctions scalaires, fonctions TABLE en ligne (inline), fonction TABLE
             multi-instructions, CTE RÉCURSIVE (graphe hydraulique), régression linéaire
             par moindres carrés en T-SQL, STRING_AGG, tarification progressive.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO

/* ---------- RÉFÉRENTIEL ---------- */
-- Lecture d'un paramètre métier (les seuils sont modifiables sans redéployer le code)
CREATE OR ALTER FUNCTION ref.fn_Param (@cle VARCHAR(50))
RETURNS DECIMAL(18,4)
AS
BEGIN
    RETURN (SELECT valeur FROM ref.Parametre WHERE cle = @cle);
END;
GO

/* ---------- RESSOURCES : barrages, pluie, neige, nappes ---------- */
CREATE OR ALTER FUNCTION hydro.fn_TauxRemplissage (@id_barrage INT)
RETURNS DECIMAL(5,2)
AS
BEGIN
    RETURN (SELECT CAST(volume_actuel_mm3 * 100.0 / capacite_mm3 AS DECIMAL(5,2))
            FROM hydro.Barrage WHERE id_barrage = @id_barrage);
END;
GO

-- État : CRITIQUE / ALERTE / NORMAL / PLEIN
CREATE OR ALTER FUNCTION hydro.fn_EtatBarrage (@id_barrage INT)
RETURNS VARCHAR(10)
AS
BEGIN
    DECLARE @taux DECIMAL(7,2), @alerte DECIMAL(5,2), @critique DECIMAL(5,2);
    SELECT @taux = volume_actuel_mm3 * 100.0 / capacite_mm3,
           @alerte = seuil_alerte_pct, @critique = seuil_critique_pct
    FROM hydro.Barrage WHERE id_barrage = @id_barrage;

    RETURN CASE WHEN @taux IS NULL     THEN NULL
                WHEN @taux < @critique THEN 'CRITIQUE'
                WHEN @taux < @alerte   THEN 'ALERTE'
                WHEN @taux >= 95       THEN 'PLEIN'
                ELSE 'NORMAL' END;
END;
GO

-- Pluie cumulée d'une région (moyenne des stations, mm)
CREATE OR ALTER FUNCTION hydro.fn_PluieCumulee (@id_region INT, @debut DATE, @fin DATE)
RETURNS DECIMAL(8,2)
AS
BEGIN
    DECLARE @total DECIMAL(8,2);
    SELECT @total = AVG(t.total_station)
    FROM (SELECT SUM(p.pluie_mm) AS total_station
          FROM hydro.Pluviometrie p
          JOIN hydro.Station_Meteo s ON s.id_station = p.id_station
          WHERE s.id_region = @id_region AND p.date_mesure BETWEEN @debut AND @fin
          GROUP BY p.id_station) t;
    RETURN ISNULL(@total, 0);
END;
GO

-- Indice de sécheresse : pluie des 30 derniers jours en % de la normale du mois (NULL en saison sèche)
CREATE OR ALTER FUNCTION hydro.fn_IndiceSecheresse (@id_region INT, @date DATE)
RETURNS DECIMAL(6,2)
AS
BEGIN
    DECLARE @normale DECIMAL(6,2) = (SELECT pluie_normale_mm FROM ref.Normale_Pluie
                                     WHERE id_region = @id_region AND mois = MONTH(@date));
    IF @normale IS NULL OR @normale < 10
        RETURN NULL;
    RETURN CAST(hydro.fn_PluieCumulee(@id_region, DATEADD(DAY, -29, @date), @date) * 100.0 / @normale AS DECIMAL(6,2));
END;
GO

-- Apport de la fonte des neiges (Mm³) : fonte (m) x surface enneigée (km²) x 0,2 (équivalent eau) x 0,3 (part qui ruisselle)
CREATE OR ALTER FUNCTION hydro.fn_ApportFonteNeige (@id_montagne INT, @date DATE)
RETURNS DECIMAL(12,4)
AS
BEGIN
    DECLARE @e_hier DECIMAL(6,2), @e_auj DECIMAL(6,2), @surface DECIMAL(10,2);
    SELECT @e_auj = epaisseur_cm FROM hydro.Enneigement WHERE id_montagne = @id_montagne AND date_mesure = @date;
    SELECT @e_hier = epaisseur_cm, @surface = surface_enneigee_km2
    FROM hydro.Enneigement WHERE id_montagne = @id_montagne AND date_mesure = DATEADD(DAY, -1, @date);

    IF @e_auj IS NULL OR @e_hier IS NULL OR @e_auj >= @e_hier
        RETURN 0;
    RETURN CAST((@e_hier - @e_auj) / 100.0 * @surface * 0.2 * 0.3 AS DECIMAL(12,4));
END;
GO

-- Jours d'autonomie s'il ne pleut plus : volume utile / (lâchers + évaporation moyens des 30 derniers jours)
CREATE OR ALTER FUNCTION hydro.fn_JoursAutonomie (@id_barrage INT)
RETURNS INT
AS
BEGIN
    DECLARE @volume_utile DECIMAL(12,4), @perte_jour DECIMAL(12,4);
    SELECT @volume_utile = volume_actuel_mm3 - capacite_mm3 * ref.fn_Param('TRANCHE_MORTE_PCT') / 100.0
    FROM hydro.Barrage WHERE id_barrage = @id_barrage;

    SELECT @perte_jour = AVG(t.lacher_mm3 + t.evaporation_mm3)
    FROM (SELECT TOP (30) lacher_mm3, evaporation_mm3 FROM hydro.Mesure_Barrage
          WHERE id_barrage = @id_barrage ORDER BY date_mesure DESC) t;

    IF @volume_utile IS NULL RETURN NULL;
    IF @volume_utile <= 0 RETURN 0;
    IF @perte_jour IS NULL OR @perte_jour <= 0 RETURN NULL;
    RETURN CAST(FLOOR(@volume_utile / @perte_jour) AS INT);
END;
GO

-- Tendance d'une nappe (m/an) par RÉGRESSION LINÉAIRE (moindres carrés) sur la profondeur
--   pente = (n.Σxy − Σx.Σy) / (n.Σx² − (Σx)²) ; > 0 : le niveau d'eau baisse
CREATE OR ALTER FUNCTION hydro.fn_TendanceNappe (@id_nappe INT, @date_fin DATE, @nb_jours INT)
RETURNS DECIMAL(8,3)
AS
BEGIN
    DECLARE @pente FLOAT;
    SELECT @pente = (COUNT(*) * SUM(x * y) - SUM(x) * SUM(y))
                    / NULLIF(COUNT(*) * SUM(x * x) - SUM(x) * SUM(x), 0)
    FROM (SELECT CAST(DATEDIFF(DAY, @date_fin, date_mesure) AS FLOAT) AS x,
                 CAST(profondeur_m AS FLOAT) AS y
          FROM hydro.Mesure_Nappe
          WHERE id_nappe = @id_nappe
            AND date_mesure > DATEADD(DAY, -@nb_jours, @date_fin) AND date_mesure <= @date_fin) t;
    RETURN CAST(@pente * 365 AS DECIMAL(8,3));
END;
GO

-- Fonction TABLE MULTI-INSTRUCTIONS : projection jour par jour d'un barrage
--   apports = moyenne des 30 derniers jours x @facteur_apport ; sorties = moyenne des 30 derniers jours
CREATE OR ALTER FUNCTION hydro.fn_ProjectionBarrage (@id_barrage INT, @nb_jours INT, @facteur_apport DECIMAL(4,2))
RETURNS @projection TABLE (
    jour INT PRIMARY KEY, date_projetee DATE, volume_mm3 DECIMAL(12,2), taux_pct DECIMAL(5,2), etat VARCHAR(10))
AS
BEGIN
    DECLARE @volume DECIMAL(14,4), @capacite DECIMAL(10,2), @alerte DECIMAL(5,2), @critique DECIMAL(5,2),
            @apport DECIMAL(12,4), @sortie DECIMAL(12,4), @derniere DATE, @j INT = 1;

    SELECT @volume = volume_actuel_mm3, @capacite = capacite_mm3, @alerte = seuil_alerte_pct, @critique = seuil_critique_pct
    FROM hydro.Barrage WHERE id_barrage = @id_barrage;

    SELECT @apport = AVG(apport_mm3) * @facteur_apport, @sortie = AVG(lacher_mm3 + evaporation_mm3), @derniere = MAX(date_mesure)
    FROM (SELECT TOP (30) apport_mm3, lacher_mm3, evaporation_mm3, date_mesure
          FROM hydro.Mesure_Barrage WHERE id_barrage = @id_barrage ORDER BY date_mesure DESC) t;

    WHILE @j <= @nb_jours AND @volume IS NOT NULL
    BEGIN
        SET @volume = @volume + ISNULL(@apport, 0) - ISNULL(@sortie, 0);
        IF @volume > @capacite SET @volume = @capacite;
        IF @volume < 0 SET @volume = 0;
        INSERT INTO @projection
        VALUES (@j, DATEADD(DAY, @j, @derniere), @volume, @volume * 100.0 / @capacite,
                CASE WHEN @volume * 100.0 / @capacite < @critique THEN 'CRITIQUE'
                     WHEN @volume * 100.0 / @capacite < @alerte THEN 'ALERTE' ELSE 'NORMAL' END);
        SET @j += 1;
    END;
    RETURN;
END;
GO

/* ---------- DISTRIBUTION ---------- */
CREATE OR ALTER FUNCTION distrib.fn_ConsommationMoyenne (@id_zone INT, @date_ref DATE, @nb_jours INT)
RETURNS DECIMAL(14,2)
AS
BEGIN
    RETURN ISNULL((SELECT AVG(volume_m3) FROM distrib.Consommation_Quotidienne
                   WHERE id_zone = @id_zone
                     AND date_conso > DATEADD(DAY, -@nb_jours, @date_ref) AND date_conso <= @date_ref), 0);
END;
GO

-- Rendement du réseau d'un secteur (%) = volume facturé / volume injecté
CREATE OR ALTER FUNCTION distrib.fn_RendementReseau (@id_secteur INT, @debut DATE, @fin DATE)
RETURNS DECIMAL(5,2)
AS
BEGIN
    RETURN (SELECT CAST(SUM(volume_facture_m3) * 100.0 / NULLIF(SUM(volume_injecte_m3), 0) AS DECIMAL(5,2))
            FROM distrib.Mesure_Secteur
            WHERE id_secteur = @id_secteur AND date_mesure BETWEEN @debut AND @fin);
END;
GO

-- Facture TTC (DH) avec tarification PROGRESSIVE par tranches + redevance fixe + TVA
CREATE OR ALTER FUNCTION distrib.fn_MontantFacture (@conso_m3 DECIMAL(8,2), @type_abonne VARCHAR(15))
RETURNS DECIMAL(10,2)
AS
BEGIN
    DECLARE @ht DECIMAL(12,4);
    SELECT @ht = SUM(CASE WHEN @conso_m3 <= borne_inf_m3 THEN 0
                          ELSE (CASE WHEN borne_sup_m3 IS NULL OR @conso_m3 < borne_sup_m3 THEN @conso_m3 ELSE borne_sup_m3 END
                                - borne_inf_m3) * prix_m3_dh END)
    FROM distrib.Tranche_Tarifaire
    WHERE type_abonne = @type_abonne;

    RETURN CAST((ISNULL(@ht, 0) + ref.fn_Param('REDEVANCE_FIXE_DH')) * (1 + ref.fn_Param('TVA_EAU_PCT') / 100.0) AS DECIMAL(10,2));
END;
GO

-- Même calcul en fonction TABLE INLINE : l'optimiseur l'intègre au plan de la requête appelante
-- (une seule passe ensembliste) au lieu d'appeler une fonction scalaire ligne par ligne.
-- Optimisation décidée à partir du Query Store (voir audit.sp_RapportPerformance, scénario 36).
CREATE OR ALTER FUNCTION distrib.fn_MontantFactureTable (@conso_m3 DECIMAL(8,2), @type_abonne VARCHAR(15))
RETURNS TABLE
AS
RETURN
(
    SELECT CAST((ISNULL(SUM(CASE WHEN @conso_m3 <= t.borne_inf_m3 THEN 0
                                 ELSE (CASE WHEN t.borne_sup_m3 IS NULL OR @conso_m3 < t.borne_sup_m3 THEN @conso_m3 ELSE t.borne_sup_m3 END
                                       - t.borne_inf_m3) * t.prix_m3_dh END), 0)
                 + MAX(p.redevance)) * (1 + MAX(p.tva) / 100.0) AS DECIMAL(10,2)) AS montant_dh
    FROM distrib.Tranche_Tarifaire t
    CROSS JOIN (SELECT (SELECT valeur FROM ref.Parametre WHERE cle = 'REDEVANCE_FIXE_DH') AS redevance,
                       (SELECT valeur FROM ref.Parametre WHERE cle = 'TVA_EAU_PCT') AS tva) p
    WHERE t.type_abonne = @type_abonne
);
GO

-- CTE RÉCURSIVE : tous les ouvrages situés en aval d'un ouvrage (impact d'une panne)
--   alimentation_secours = 1 si l'ouvrage reçoit aussi de l'eau d'une source non touchée
CREATE OR ALTER FUNCTION distrib.fn_OuvragesImpactes (@id_ouvrage INT)
RETURNS TABLE
AS
RETURN
(
    WITH aval AS (
        SELECT l.id_aval AS id_ouvrage, 1 AS niveau,
               CAST(CONCAT(o.code, N' > ', o2.code) AS NVARCHAR(400)) AS chemin
        FROM distrib.Liaison_Hydraulique l
        JOIN distrib.Ouvrage o  ON o.id_ouvrage = l.id_amont
        JOIN distrib.Ouvrage o2 ON o2.id_ouvrage = l.id_aval
        WHERE l.id_amont = @id_ouvrage
        UNION ALL
        SELECT l.id_aval, a.niveau + 1, CAST(CONCAT(a.chemin, N' > ', o.code) AS NVARCHAR(400))
        FROM aval a
        JOIN distrib.Liaison_Hydraulique l ON l.id_amont = a.id_ouvrage
        JOIN distrib.Ouvrage o ON o.id_ouvrage = l.id_aval
        WHERE a.niveau < 10                                        -- garde-fou contre les cycles
    )
    SELECT o.id_ouvrage, o.code, o.nom, o.type_ouvrage, o.population_desservie,
           MIN(a.niveau) AS niveau, MIN(a.chemin) AS chemin,
           CAST(CASE WHEN EXISTS (SELECT 1 FROM distrib.Liaison_Hydraulique l
                                  WHERE l.id_aval = o.id_ouvrage
                                    AND l.id_amont <> @id_ouvrage
                                    AND l.id_amont NOT IN (SELECT id_ouvrage FROM aval))
                     THEN 1 ELSE 0 END AS BIT) AS alimentation_secours
    FROM aval a
    JOIN distrib.Ouvrage o ON o.id_ouvrage = a.id_ouvrage
    GROUP BY o.id_ouvrage, o.code, o.nom, o.type_ouvrage, o.population_desservie
);
GO

/* ---------- QUALITÉ ---------- */
-- Liste des paramètres hors norme (NULL si l'analyse est conforme)
CREATE OR ALTER FUNCTION qualite.fn_NonConformites (
    @ph DECIMAL(4,2), @turbidite DECIMAL(7,2), @chlore DECIMAL(5,2), @nitrates DECIMAL(6,2),
    @conductivite DECIMAL(7,1), @coliformes INT)
RETURNS NVARCHAR(200)
AS
BEGIN
    DECLARE @liste NVARCHAR(200);
    SELECT @liste = STRING_AGG(CONCAT(n.libelle, N' (', v.valeur, N' ', n.unite, N')'), N', ')
    FROM (VALUES ('PH', CAST(@ph AS DECIMAL(10,2))), ('TURBIDITE', @turbidite), ('CHLORE', @chlore),
                 ('NITRATES', @nitrates), ('CONDUCTIVITE', @conductivite), ('COLIFORMES', @coliformes)) v(parametre, valeur)
    JOIN qualite.Norme n ON n.parametre = v.parametre
    WHERE v.valeur IS NOT NULL
      AND (v.valeur < n.valeur_min OR v.valeur > n.valeur_max);
    RETURN @liste;
END;
GO

/* ---------- PILOTAGE ---------- */
-- Bilan hydrique d'une journée par région : demande vs barrages / eau de mer / nappes
CREATE OR ALTER FUNCTION pilotage.fn_BilanQuotidien (@date DATE)
RETURNS TABLE
AS
RETURN
(
    SELECT r.id_region, r.nom AS region,
           ISNULL(c.conso_m3, 0)   AS consommation_m3,
           ISNULL(l.lacher_m3, 0)  AS fourni_barrages_m3,
           ISNULL(d.dessal_m3, 0)  AS fourni_dessalement_m3,
           ISNULL(n.nappe_m3, 0)   AS fourni_nappes_m3,
           ISNULL(c.conso_m3, 0) - ISNULL(l.lacher_m3, 0) - ISNULL(d.dessal_m3, 0) - ISNULL(n.nappe_m3, 0) AS solde_m3,
           CAST(ISNULL(d.dessal_m3, 0) * 100.0 / NULLIF(c.conso_m3, 0) AS DECIMAL(5,1)) AS part_eau_de_mer_pct,
           CAST(ISNULL(n.nappe_m3, 0)  * 100.0 / NULLIF(c.conso_m3, 0) AS DECIMAL(5,1)) AS part_nappes_pct
    FROM ref.Region r
    OUTER APPLY (SELECT SUM(cq.volume_m3) AS conso_m3
                 FROM distrib.Consommation_Quotidienne cq
                 JOIN distrib.Zone_Consommation z ON z.id_zone = cq.id_zone
                 WHERE z.id_region = r.id_region AND cq.date_conso = @date) c
    OUTER APPLY (SELECT SUM(mb.lacher_mm3) * 1000000 AS lacher_m3
                 FROM hydro.Mesure_Barrage mb
                 JOIN hydro.Barrage b ON b.id_barrage = mb.id_barrage
                 WHERE b.id_region = r.id_region AND mb.date_mesure = @date) l
    OUTER APPLY (SELECT SUM(pd.volume_m3) AS dessal_m3
                 FROM mer.Production_Dessalement pd
                 JOIN mer.Station_Dessalement sd ON sd.id_station_dess = pd.id_station_dess
                 WHERE sd.id_region = r.id_region AND pd.date_prod = @date AND pd.statut = 'Realisee') d
    OUTER APPLY (SELECT SUM(mn.prelevement_m3) AS nappe_m3
                 FROM hydro.Mesure_Nappe mn
                 JOIN hydro.Nappe na ON na.id_nappe = mn.id_nappe
                 WHERE na.id_region = r.id_region AND mn.date_mesure = @date) n
);
GO
PRINT N'03 — Fonctions créées.';
GO

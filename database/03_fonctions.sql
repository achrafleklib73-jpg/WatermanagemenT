/* =====================================================================================
   SIGIE-Q — Fichier 03 : fonctions
   - qualité : classe, conformité, indice CCME (Conseil canadien des ministres de l'environnement)
   - propagation : temps de transfert et atténuation le long de l'oued
   - traçage : similarité cosinus entre l'empreinte observée et l'empreinte des sources amont
   - procédé : modèle physique simplifié de la station (« jumeau numérique ») utilisé pour simuler
     l'exploitation et pour évaluer les doses recommandées par le modèle d'IA
   - réseau : décroissance du chlore résiduel
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE QualiteEau;
GO

/* ---------------------------------------------------------------- Configuration */
CREATE OR ALTER FUNCTION ref.fn_Parametre (@code VARCHAR(40))
RETURNS FLOAT
WITH SCHEMABINDING
AS
BEGIN
    RETURN (SELECT valeur FROM ref.Parametre WHERE code = @code);
END;
GO

/* ---------------------------------------------------------------- Qualité */
-- Classe de qualité (1 = excellente ... 5 = très mauvaise) selon la grille du paramètre.
CREATE OR ALTER FUNCTION mesure.fn_ClasseQualite (@id_parametre INT, @valeur FLOAT)
RETURNS TINYINT
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @sens CHAR(1) = (SELECT sens_degradation FROM ref.Parametre_Qualite WHERE id_parametre = @id_parametre);
    IF NOT EXISTS (SELECT 1 FROM ref.Grille_Qualite WHERE id_parametre = @id_parametre) RETURN NULL;
    RETURN COALESCE((SELECT MIN(classe) FROM ref.Grille_Qualite
                     WHERE id_parametre = @id_parametre
                       AND ((@sens = '+' AND @valeur <= borne) OR (@sens = '-' AND @valeur >= borne))), 5);
END;
GO

-- Conformité d'une valeur à la norme d'un usage (1 si aucune norme ne s'applique).
CREATE OR ALTER FUNCTION mesure.fn_EstConforme (@id_parametre INT, @usage VARCHAR(12), @valeur FLOAT)
RETURNS BIT
WITH SCHEMABINDING
AS
BEGIN
    RETURN COALESCE((SELECT IIF((valeur_min IS NULL OR @valeur >= valeur_min) AND (valeur_max IS NULL OR @valeur <= valeur_max), 1, 0)
                     FROM ref.Norme WHERE id_parametre = @id_parametre AND usage = @usage), 1);
END;
GO

-- Usage réglementaire d'un point : eau distribuée (sorties de station, réseau) ou ressource.
CREATE OR ALTER FUNCTION terrain.fn_UsagePoint (@type_point VARCHAR(15))
RETURNS VARCHAR(12)
WITH SCHEMABINDING
AS
BEGIN
    RETURN IIF(@type_point IN ('SORTIE_STATION','RESEAU'), 'EAU_POTABLE', 'EAU_BRUTE');
END;
GO

/* Indice de qualité CCME (WQI) sur une période, objectifs = borne de la classe « bonne ».
   F1 : part des paramètres en dépassement ; F2 : part des analyses en dépassement ;
   F3 : amplitude moyenne des dépassements. Indice = 100 - racine(F1² + F2² + F3²) / 1,732. */
CREATE OR ALTER FUNCTION mesure.fn_IndiceCCME (@id_point INT, @debut DATE, @fin DATE)
RETURNS TABLE
AS
RETURN
WITH analyses AS (
    SELECT r.id_parametre, r.valeur, g.borne AS objectif, pq.sens_degradation AS sens
    FROM mesure.Resultat_Analyse r
    JOIN mesure.Prelevement p ON p.id_prelevement = r.id_prelevement
    JOIN ref.Grille_Qualite g ON g.id_parametre = r.id_parametre AND g.classe = 2
    JOIN ref.Parametre_Qualite pq ON pq.id_parametre = r.id_parametre
    WHERE p.id_point = @id_point AND p.date_prelevement BETWEEN @debut AND @fin
), excursions AS (
    SELECT id_parametre,
           CASE WHEN sens = '+' AND valeur > objectif THEN valeur / NULLIF(objectif, 0) - 1
                WHEN sens = '-' AND valeur < objectif THEN objectif / NULLIF(valeur, 0.01) - 1
                ELSE 0 END AS excursion
    FROM analyses
), facteurs AS (
    SELECT 100.0 * COUNT(DISTINCT IIF(excursion > 0, id_parametre, NULL)) / NULLIF(COUNT(DISTINCT id_parametre), 0) AS F1,
           100.0 * SUM(IIF(excursion > 0, 1, 0)) / NULLIF(COUNT(*), 0) AS F2,
           SUM(excursion) / NULLIF(COUNT(*), 0) AS nse,
           COUNT(*) AS nb_analyses
    FROM excursions
)
SELECT nb_analyses, F1, F2, nse / (0.01 * nse + 0.01) AS F3,
       CAST(100 - SQRT(SQUARE(F1) + SQUARE(F2) + SQUARE(nse / (0.01 * nse + 0.01))) / 1.732 AS DECIMAL(5,1)) AS indice,
       CASE WHEN nb_analyses = 0 THEN NULL
            WHEN 100 - SQRT(SQUARE(F1) + SQUARE(F2) + SQUARE(nse / (0.01 * nse + 0.01))) / 1.732 >= 95 THEN N'Excellente'
            WHEN 100 - SQRT(SQUARE(F1) + SQUARE(F2) + SQUARE(nse / (0.01 * nse + 0.01))) / 1.732 >= 80 THEN N'Bonne'
            WHEN 100 - SQRT(SQUARE(F1) + SQUARE(F2) + SQUARE(nse / (0.01 * nse + 0.01))) / 1.732 >= 65 THEN N'Moyenne'
            WHEN 100 - SQRT(SQUARE(F1) + SQUARE(F2) + SQUARE(nse / (0.01 * nse + 0.01))) / 1.732 >= 45 THEN N'Médiocre'
            ELSE N'Mauvaise' END AS categorie
FROM facteurs
WHERE nb_analyses > 0;
GO

/* ---------------------------------------------------------------- Propagation le long de l'oued */
-- Part d'une perturbation qui atteint un point situé à @distance_km en aval.
-- Les bactéries disparaissent plus vite (mortalité, sédimentation) ; la retenue dilue fortement.
CREATE OR ALTER FUNCTION terrain.fn_Attenuation (@distance_km FLOAT, @famille VARCHAR(20), @traverse_retenue BIT)
RETURNS FLOAT
WITH SCHEMABINDING
AS
BEGIN
    IF @distance_km < 0 RETURN 0;
    DECLARE @L FLOAT = IIF(@famille IN ('MICROBIOLOGIQUE'),
                           (SELECT valeur FROM ref.Parametre WHERE code = 'LONGUEUR_ATTENUATION_MICRO_KM'),
                           (SELECT valeur FROM ref.Parametre WHERE code = 'LONGUEUR_ATTENUATION_KM'));
    RETURN EXP(-@distance_km / @L)
         * IIF(@traverse_retenue = 1, (SELECT valeur FROM ref.Parametre WHERE code = 'FACTEUR_DILUTION_RETENUE'), 1.0);
END;
GO

-- Points atteints par une pollution partie du PK @pk_origine à la date @date_origine.
CREATE OR ALTER FUNCTION terrain.fn_PropagationDepuis (@pk_origine FLOAT, @date_origine DATE)
RETURNS TABLE
AS
RETURN
SELECT p.id_point, p.code, p.type_point, CAST(p.pk_km - @pk_origine AS FLOAT) AS distance_km,
       CAST((p.pk_km - @pk_origine) / v.vitesse AS DECIMAL(6,2)) AS delai_j,
       DATEADD(DAY, CAST(ROUND((p.pk_km - @pk_origine) / v.vitesse, 0) AS INT), @date_origine) AS date_arrivee,
       CAST(terrain.fn_Attenuation(p.pk_km - @pk_origine, 'PHYSICO_CHIMIQUE',
            IIF(p.type_point IN ('RETENUE','CAPTAGE') AND @pk_origine < 190, 1, 0)) AS DECIMAL(5,3)) AS attenuation
FROM terrain.Point_Surveillance p
CROSS JOIN (SELECT valeur AS vitesse FROM ref.Parametre WHERE code = 'VITESSE_PROPAGATION_KM_J') v
WHERE p.pk_km IS NOT NULL AND p.pk_km >= @pk_origine AND p.actif = 1;
GO

/* ---------------------------------------------------------------- Traçage par empreinte */
/* @empreinte : JSON des écarts observés au comportement normal, ex. {"NH4":1.8,"COND":120,"O2":-2.1}.
   Chaque paramètre est ramené à l'échelle de l'apport maximal des sources, puis on calcule la
   similarité cosinus avec l'empreinte de chaque source située EN AMONT du point de détection. */
CREATE OR ALTER FUNCTION terrain.fn_TracerParEmpreinte (@id_point INT, @empreinte NVARCHAR(MAX))
RETURNS TABLE
AS
RETURN
WITH observe AS (
    SELECT pq.id_parametre, TRY_CAST(j.[value] AS FLOAT) AS ecart
    FROM OPENJSON(@empreinte) j
    JOIN ref.Parametre_Qualite pq ON pq.code = j.[key] COLLATE DATABASE_DEFAULT
), echelle AS (
    SELECT id_parametre, MAX(ABS(apport)) AS e FROM terrain.Signature_Source GROUP BY id_parametre
), candidats AS (
    SELECT s.id_source, s.code, s.nom, s.type_source, s.pk_km
    FROM terrain.Source_Pollution s
    JOIN terrain.Point_Surveillance p ON p.id_point = @id_point
    WHERE p.pk_km IS NOT NULL AND s.pk_km < p.pk_km
), produit AS (
    SELECT c.id_source,
           SUM(COALESCE(o.ecart / e.e, 0) * COALESCE(sg.apport / e.e, 0)) AS scalaire,
           SQRT(SUM(SQUARE(COALESCE(sg.apport / e.e, 0)))) AS norme_source
    FROM candidats c
    CROSS JOIN echelle e
    LEFT JOIN observe o ON o.id_parametre = e.id_parametre
    LEFT JOIN terrain.Signature_Source sg ON sg.id_source = c.id_source AND sg.id_parametre = e.id_parametre
    WHERE o.id_parametre IS NOT NULL               -- seules les grandeurs observées comptent
    GROUP BY c.id_source
), norme_obs AS (
    SELECT SQRT(SUM(SQUARE(o.ecart / e.e))) AS n FROM observe o JOIN echelle e ON e.id_parametre = o.id_parametre
)
SELECT c.id_source, c.code, c.nom, c.type_source, c.pk_km,
       CAST(p.scalaire / NULLIF(p.norme_source * n.n, 0) AS DECIMAL(5,3)) AS similarite,
       ROW_NUMBER() OVER (ORDER BY p.scalaire / NULLIF(p.norme_source * n.n, 0) DESC) AS rang
FROM produit p
JOIN candidats c ON c.id_source = p.id_source
CROSS JOIN norme_obs n;
GO

/* ---------------------------------------------------------------- Modèle de procédé (jumeau numérique) */
/* Relations simplifiées mais physiquement cohérentes :
   - dose optimale de coagulant d* = 6 + 3,5·ln(1+turbidité) + 0,9·COT ; efficacité e = 1 - exp(-2,2·dose/d*)
   - eau décantée = turbidité·(1 - 0,93·e) + 0,3 ; eau filtrée = 0,05 + 0,12·décantée
   - aluminium résiduel : croît avec le surdosage ; charbon actif : abat pesticides et COT
   - demande en chlore = 0,3 + 0,35·COT + 2,5·NH4 + 0,02·T ; résiduel = dose - demande
   - THM (sous-produits) = 12·COT^0,9·Cl^0,6·(1 + 0,03·(T - 15))
   - dénitratation : une part du débit passe sur résine (abattement de 90 % des nitrates)
   Coûts : réactifs (DH/kg), sel de régénération, énergie (pompage, lavages, résines). */
CREATE OR ALTER FUNCTION traitement.fn_ModeleProcede
(   @turbidite FLOAT, @cot FLOAT, @ammonium FLOAT, @temperature FLOAT, @pesticides FLOAT, @nitrates FLOAT,
    @dose_coagulant FLOAT, @dose_cap FLOAT, @dose_chlore FLOAT, @taux_denitratation FLOAT )
RETURNS TABLE
AS
RETURN
WITH e AS (
    SELECT 1 - EXP(-2.2 * @dose_coagulant / (6 + 3.5 * LOG(1 + @turbidite) + 0.9 * @cot)) AS eff,
           @dose_coagulant / (6 + 3.5 * LOG(1 + @turbidite) + 0.9 * @cot) AS ratio
), s AS (
    SELECT eff, ratio,
           0.05 + 0.12 * (@turbidite * (1 - 0.93 * eff) + 0.3) AS turb_traitee,
           @cot * (1 - 0.35 * eff) * (1 - 0.25 * (1 - EXP(-@dose_cap / 15.0))) AS cot_traite
    FROM e
), c AS (
    SELECT s.*, GREATEST(@dose_chlore - (0.3 + 0.35 * cot_traite + 2.5 * @ammonium + 0.02 * @temperature), 0) AS chlore_res
    FROM s
)
SELECT CAST(turb_traitee AS DECIMAL(5,2)) AS turbidite_traitee,
       CAST(cot_traite AS DECIMAL(5,2)) AS cot_traite,
       CAST(chlore_res AS DECIMAL(4,2)) AS chlore_residuel,
       CAST(IIF(@dose_coagulant > 0, 35 + 600 * SQUARE(GREATEST(ratio - 1, 0)) + 40 * GREATEST(0.8 - ratio, 0), 15) AS DECIMAL(6,1)) AS aluminium,
       CAST(IIF(@dose_chlore > 0, 12 * POWER(GREATEST(cot_traite, 0.1), 0.9) * POWER(@dose_chlore, 0.6) * (1 + 0.03 * (@temperature - 15)), 0) AS DECIMAL(6,1)) AS thm,
       CAST(@nitrates * (1 - 0.9 * @taux_denitratation / 100) AS DECIMAL(6,2)) AS nitrates_traite,
       CAST(@pesticides * (1 - 0.1 * eff) * EXP(-@dose_cap / 12.0) AS DECIMAL(6,3)) AS pesticides_traite,
       CAST(CASE WHEN chlore_res < 0.1 THEN 3 WHEN turb_traitee > 1 THEN 1 ELSE 0 END AS SMALLINT) AS ecoli_traite,
       CAST(IIF(@taux_denitratation > 0 OR @dose_coagulant = 0, 0.55 + 0.4 * @taux_denitratation / 100, 0.35 + 0.002 * @turbidite) AS DECIMAL(6,3)) AS energie_kwh_m3,
       CAST((@dose_coagulant * 2.80 + @dose_cap * 22.0 + @dose_chlore * 9.50) / 1000.0
            + 0.9 * 0.25 * @taux_denitratation / 100
            + 1.1 * IIF(@taux_denitratation > 0 OR @dose_coagulant = 0, 0.55 + 0.4 * @taux_denitratation / 100, 0.35 + 0.002 * @turbidite)
            AS DECIMAL(8,4)) AS cout_dh_m3
FROM c;
GO

/* Pénalité de non-conformité d'une eau produite (0 = tous les objectifs internes sont respectés). */
CREATE OR ALTER FUNCTION traitement.fn_Violations
(   @turbidite FLOAT, @chlore FLOAT, @thm FLOAT, @aluminium FLOAT, @nitrates FLOAT, @pesticides FLOAT )
RETURNS TABLE
AS
RETURN
SELECT IIF(@turbidite  > ref.fn_Parametre('OBJECTIF_TURBIDITE_SORTIE'), 1, 0)
     + IIF(@chlore     < ref.fn_Parametre('OBJECTIF_CHLORE_MIN') OR @chlore > ref.fn_Parametre('OBJECTIF_CHLORE_MAX'), 1, 0)
     + IIF(@thm        > ref.fn_Parametre('OBJECTIF_THM_MAX'), 1, 0)
     + IIF(@aluminium  > ref.fn_Parametre('OBJECTIF_ALUMINIUM_MAX'), 1, 0)
     + IIF(@nitrates   > ref.fn_Parametre('OBJECTIF_NITRATES_MAX'), 1, 0)
     + IIF(@pesticides > ref.fn_Parametre('OBJECTIF_PESTICIDES_MAX'), 1, 0) AS nb_violations,
       CONCAT_WS(', ',
         IIF(@turbidite  > ref.fn_Parametre('OBJECTIF_TURBIDITE_SORTIE'), N'turbidité', NULL),
         IIF(@chlore     < ref.fn_Parametre('OBJECTIF_CHLORE_MIN'), N'chlore insuffisant', NULL),
         IIF(@chlore     > ref.fn_Parametre('OBJECTIF_CHLORE_MAX'), N'chlore excessif', NULL),
         IIF(@thm        > ref.fn_Parametre('OBJECTIF_THM_MAX'), N'THM', NULL),
         IIF(@aluminium  > ref.fn_Parametre('OBJECTIF_ALUMINIUM_MAX'), N'aluminium', NULL),
         IIF(@nitrates   > ref.fn_Parametre('OBJECTIF_NITRATES_MAX'), N'nitrates', NULL),
         IIF(@pesticides > ref.fn_Parametre('OBJECTIF_PESTICIDES_MAX'), N'pesticides', NULL)) AS detail;
GO

/* ---------------------------------------------------------------- Réseau */
-- Chlore résiduel après @temps_h heures de séjour (cinétique d'ordre 1, correction de température).
CREATE OR ALTER FUNCTION reseau.fn_ChloreApresSejour (@chlore_sortie FLOAT, @temps_h FLOAT, @temperature FLOAT)
RETURNS FLOAT
WITH SCHEMABINDING
AS
BEGIN
    RETURN @chlore_sortie * EXP(-(SELECT valeur FROM ref.Parametre WHERE code = 'DECROISSANCE_CHLORE_H')
                                 * @temps_h * POWER(1.07, @temperature - 20));
END;
GO

PRINT N'03 — Fonctions créées.';
GO


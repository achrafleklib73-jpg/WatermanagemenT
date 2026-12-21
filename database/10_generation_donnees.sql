/* =====================================================================================
   SIGIE-Q — Fichier 10 : génération d'un jeu de données réaliste sur deux ans
   Le simulateur produit des données cohérentes ENTRE ELLES, ce qui permet d'évaluer objectivement
   la détection, le traçage, les prévisions et l'optimisation (la vérité terrain est connue) :
     1. météo (pluie saisonnière, température, ensoleillement)
     2. événements de pollution (débordements, rejets, déversements, lessivage) -> mesure.Evenement_Simule
     3. qualité « vraie » de l'eau en chaque point : fond hydrologique + panaches propagés vers l'aval
     4. sondes (avec trous de transmission, panne prolongée, capteur figé, valeurs aberrantes)
     5. laboratoire (hebdomadaire + prélèvements renforcés, nappes, sorties de station, réseau)
     6. exploitation des stations (doses de l'opérateur, essais, eau produite par le jumeau numérique)
     7. réseau (chlore résiduel, plaintes), équipements (dégradation avant panne, colmatage des filtres)
   Aléa reproductible : ref.fn_Alea / ref.fn_Gauss dérivent un nombre d'un hachage MD5 (même graine,
   mêmes données à chaque déploiement).
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET XACT_ABORT ON;
GO
USE QualiteEau;
GO

CREATE OR ALTER FUNCTION ref.fn_Alea (@cle NVARCHAR(200))
RETURNS FLOAT
WITH SCHEMABINDING
AS
BEGIN
    RETURN CAST(CAST(SUBSTRING(HASHBYTES('MD5', @cle), 1, 4) AS BINARY(4)) AS BIGINT) / 4294967296.0;
END;
GO
CREATE OR ALTER FUNCTION ref.fn_Gauss (@cle NVARCHAR(200))
RETURNS FLOAT
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @h VARBINARY(16) = HASHBYTES('MD5', @cle);
    RETURN SQRT(-2 * LOG((CAST(CAST(SUBSTRING(@h, 1, 4) AS BINARY(4)) AS BIGINT) + 1) / 4294967297.0))
         * COS(2 * PI() * CAST(CAST(SUBSTRING(@h, 5, 4) AS BINARY(4)) AS BIGINT) / 4294967296.0);
END;
GO

EXEC sys.sp_set_session_context @key = N'chargement_masse', @value = 1;
GO

/* =====================================================================================
   1. MÉTÉO ET VARIABLES HYDROLOGIQUES
   ===================================================================================== */
INSERT INTO mesure.Meteo (date_jour, pluie_mm, temperature_air_c, ensoleillement_h)
SELECT c.date_jour,
       CAST(IIF(u.u1 < u.p, LEAST(-LOG(u.u2 + 1e-9) * u.moy, 120), 0) AS DECIMAL(5,1)),
       CAST(19 + 8.5 * SIN(2 * PI() * (c.jour_annee - 115) / 365.0) + 2.0 * ref.fn_Gauss(CONCAT('tair', c.date_jour)) AS DECIMAL(4,1)),
       CAST(GREATEST(LEAST(8 + 3 * SIN(2 * PI() * (c.jour_annee - 80) / 365.0) - IIF(u.u1 < u.p, 4, 0)
                           + 0.8 * ref.fn_Gauss(CONCAT('soleil', c.date_jour)), 14.5), 0) AS DECIMAL(3,1))
FROM ref.Calendrier c
CROSS APPLY (SELECT ref.fn_Alea(CONCAT('pluie1', c.date_jour)) AS u1, ref.fn_Alea(CONCAT('pluie2', c.date_jour)) AS u2,
                    CASE WHEN c.mois IN (11,12,1,2) THEN 0.32 WHEN c.mois IN (3,10) THEN 0.25 WHEN c.mois = 4 THEN 0.20
                         WHEN c.mois IN (5,9) THEN 0.10 ELSE 0.03 END AS p,
                    IIF(c.mois IN (11,12,1,2,3), 8.0, 6.0) AS moy) u;

-- #J : un jour = pluie, ruissellement rapide (oued) et lent (retenue), températures moyennes, stock de nutriments
SELECT c.date_jour AS d, ROW_NUMBER() OVER (ORDER BY c.date_jour) - 1 AS n, c.jour_annee, c.mois,
       CAST(c.campagne_sucriere AS INT) AS campagne_sucriere, CAST(c.periode_fertilisation AS INT) AS fert,
       CAST(m.pluie_mm AS FLOAT) AS pluie, CAST(m.temperature_air_c AS FLOAT) AS tair, CAST(m.ensoleillement_h AS FLOAT) AS soleil,
       x.ruiss, x.ruiss_lent, COALESCE(x.tair7, m.temperature_air_c) AS tair7,
       COALESCE(x.tair_lag, x.tair7, m.temperature_air_c) AS tair_lag, COALESCE(x.soleil_lag, m.ensoleillement_h) AS soleil_lag,
       x.stock_p, 1 + 0.03 * x.ruiss AS dil
INTO #J
FROM ref.Calendrier c
JOIN mesure.Meteo m ON m.date_jour = c.date_jour
CROSS APPLY (SELECT SUM(IIF(k <= 9, m2.pluie_mm * POWER(CAST(0.6 AS FLOAT), k), 0)) AS ruiss,
                    SUM(IIF(k <= 40, m2.pluie_mm * POWER(CAST(0.9 AS FLOAT), k), 0)) / 5.0 AS ruiss_lent,
                    AVG(IIF(k <= 6, CAST(m2.temperature_air_c AS FLOAT), NULL)) AS tair7,
                    AVG(IIF(k BETWEEN 7 AND 14, CAST(m2.temperature_air_c AS FLOAT), NULL)) AS tair_lag,
                    AVG(IIF(k BETWEEN 7 AND 14, CAST(m2.ensoleillement_h AS FLOAT), NULL)) AS soleil_lag,
                    SUM(IIF(k BETWEEN 7 AND 120, CAST(m2.pluie_mm AS FLOAT), 0)) AS stock_p
             FROM mesure.Meteo m2
             CROSS APPLY (SELECT DATEDIFF(DAY, m2.date_jour, c.date_jour) AS k) kk
             WHERE m2.date_jour BETWEEN DATEADD(DAY, -120, c.date_jour) AND c.date_jour) x;
CREATE UNIQUE CLUSTERED INDEX IX_J ON #J (d);

SELECT TOP (40) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS k INTO #K FROM sys.all_objects;
PRINT N'10.1 — Météo générée.';
GO

/* =====================================================================================
   2. ÉVÉNEMENTS DE POLLUTION (vérité terrain)
   ===================================================================================== */
DECLARE @debut DATE = (SELECT MIN(date_jour) FROM ref.Calendrier), @fin DATE = (SELECT MAX(date_jour) FROM ref.Calendrier);

WITH c AS (
    SELECT j.d, s.id_source, s.code, j.pluie, j.campagne_sucriere, j.fert,
           ref.fn_Alea(CONCAT('evt', s.code, j.d)) AS u, ref.fn_Alea(CONCAT('evt2', s.code, j.d)) AS u2,
           ref.fn_Alea(CONCAT('evt3', s.code, j.d)) AS u3
    FROM #J j CROSS JOIN terrain.Source_Pollution s
    WHERE j.d BETWEEN DATEADD(DAY, 21, @debut) AND DATEADD(DAY, -6, @fin)
), sel AS (
    SELECT c.*, t.type_evenement
    FROM c
    CROSS APPLY (SELECT CASE
        WHEN c.code = 'STEP-VILLE'    AND c.pluie > 18 AND c.u < 0.70 THEN 'DEBORDEMENT_STEP'
        WHEN c.code = 'REJETS-DOUARS' AND c.pluie > 12 AND c.u < 0.35 THEN 'REJET_ANORMAL'
        WHEN c.code = 'SUCRERIE'      AND c.campagne_sucriere = 1 AND c.u < 0.05 THEN 'REJET_ANORMAL'
        WHEN c.code = 'TANNERIE'      AND c.u < 0.011 THEN 'REJET_ANORMAL'
        WHEN c.code = 'TANNERIE'      AND c.u < 0.014 THEN 'DEVERSEMENT_ACCIDENTEL'
        WHEN c.code = 'ZI-METAUX'     AND c.u < 0.009 THEN 'DEVERSEMENT_ACCIDENTEL'
        WHEN c.code = 'PERIM-IRRIGUE' AND c.fert = 1 AND c.pluie > 10 AND c.u < 0.60 THEN 'LESSIVAGE_AGRICOLE'
        WHEN c.code = 'ELEVAGE'       AND c.u < 0.012 THEN 'REJET_ANORMAL' END AS type_evenement) t
    WHERE t.type_evenement IS NOT NULL
), espaces AS (           -- deux événements d'une même source sont séparés d'au moins 12 jours
    SELECT sel.*, DATEDIFF(DAY, LAG(d) OVER (PARTITION BY id_source ORDER BY d), d) AS ecart FROM sel
)
INSERT INTO mesure.Evenement_Simule (id_source, type_evenement, date_debut, duree_j, intensite, description)
SELECT id_source, type_evenement, d,
       CASE type_evenement WHEN 'DEBORDEMENT_STEP' THEN 1 + FLOOR(u2 * 2) WHEN 'LESSIVAGE_AGRICOLE' THEN 3 + FLOOR(u2 * 4)
                           WHEN 'DEVERSEMENT_ACCIDENTEL' THEN 1 + FLOOR(u2 * 2)
                           ELSE IIF(code = 'SUCRERIE', 2 + FLOOR(u2 * 4), 1 + FLOOR(u2 * 3)) END,
       ROUND(CASE type_evenement WHEN 'DEVERSEMENT_ACCIDENTEL' THEN IIF(code = 'TANNERIE', 1.5, 0.9) + 1.2 * u3 ELSE 0.6 + 0.9 * u3 END, 2),
       CASE type_evenement
            WHEN 'DEBORDEMENT_STEP'       THEN CONCAT(N'Débordement par temps de pluie (', pluie, N' mm)')
            WHEN 'LESSIVAGE_AGRICOLE'     THEN CONCAT(N'Lessivage des sols fertilisés après ', pluie, N' mm de pluie')
            WHEN 'DEVERSEMENT_ACCIDENTEL' THEN N'Déversement accidentel (rupture de bac, vanne ouverte)'
            ELSE N'Rejet hors autorisation' END
FROM espaces
WHERE ecart IS NULL OR ecart > 12;

PRINT CONCAT(N'10.2 — ', @@ROWCOUNT, N' événements de pollution simulés.');
GO

/* =====================================================================================
   3. QUALITÉ « VRAIE » DE L'EAU AUX POINTS DE SURFACE
   ===================================================================================== */
SELECT id_point, code, type_point, CAST(pk_km AS FLOAT) AS pk, IIF(type_point IN ('RETENUE','CAPTAGE'), 1, 0) AS res
INTO #Pts FROM terrain.Point_Surveillance WHERE type_point IN ('RIVIERE','RETENUE','CAPTAGE');

-- 3a. panaches : chaque événement atteint les points aval avec retard, atténuation et étalement
DECLARE @v FLOAT = ref.fn_Parametre('VITESSE_PROPAGATION_KM_J');
SELECT p.id_point, DATEADD(DAY, a.arrivee + k.k, e.date_debut) AS d, pq.code,
       SUM(sg.apport * e.intensite * terrain.fn_Attenuation(p.pk - s.pk_km, pq.famille, a.retenue) * pr.f) AS inc
INTO #Eff
FROM mesure.Evenement_Simule e
JOIN terrain.Source_Pollution s ON s.id_source = e.id_source
JOIN #Pts p ON p.pk > s.pk_km
CROSS APPLY (SELECT CAST(ROUND((p.pk - s.pk_km) / @v, 0) AS INT) AS arrivee, IIF(p.res = 1 AND s.pk_km < 190, 1, 0) AS retenue) a
JOIN #K k ON k.k <= e.duree_j + IIF(p.res = 1, 5, 0)
CROSS APPLY (SELECT CASE WHEN p.res = 1 THEN IIF(k.k < e.duree_j, IIF(k.k = 0, 0.5, 1.0), POWER(CAST(0.6 AS FLOAT), k.k - e.duree_j + 1))
                         ELSE IIF(k.k < e.duree_j, 1.0, 0.35) END AS f) pr
JOIN terrain.Signature_Source sg ON sg.id_source = e.id_source
JOIN ref.Parametre_Qualite pq ON pq.id_parametre = sg.id_parametre
GROUP BY p.id_point, DATEADD(DAY, a.arrivee + k.k, e.date_debut), pq.code;
CREATE CLUSTERED INDEX IX_Eff ON #Eff (id_point, d, code);

-- 3b. fond hydrologique : saison, débit, pression chronique des rejets autorisés, efflorescences dans la retenue
SELECT p.id_point, p.code AS point, p.res, p.pk, j.d, j.n, j.fert, j.ruiss, j.ruiss_lent, j.dil, j.tair,
       t.tw, ch.chla, o.o2sat
INTO #Fond
FROM #Pts p CROSS JOIN #J j
CROSS APPLY (SELECT IIF(p.res = 1, 0.6 * j.tair7 + 6.5 - IIF(p.type_point = 'CAPTAGE', 1.0, 0), 0.75 * j.tair + 3)
                    + 0.4 * ref.fn_Gauss(CONCAT(p.code, j.d, 'TEMP')) AS tw) t
CROSS APPLY (SELECT 0.6 * j.tair_lag + 6.5 AS tw_lag, LEAST(1 + j.stock_p / 80.0, 3.0) AS indice_p) l
CROSS APPLY (SELECT IIF(p.res = 1,
                 (2 + 70 / (1 + EXP(-(l.tw_lag - 23) / 1.5)) * (l.indice_p / 3.0) * (j.soleil_lag / 11.0))
                   * IIF(p.type_point = 'CAPTAGE', 0.7, 1.0) * EXP(0.12 * ref.fn_Gauss(CONCAT(p.code, j.d, 'CHLA'))),
                 1.2 + 0.006 * p.pk * IIF(t.tw > 20, 1, 0.4) + 0.3 * ABS(ref.fn_Gauss(CONCAT(p.code, j.d, 'CHLA')))) AS chla) ch
CROSS APPLY (SELECT 14.62 - 0.3898 * t.tw + 0.006969 * t.tw * t.tw - 0.00005897 * t.tw * t.tw * t.tw AS o2sat) o;

-- 3c. format long : une ligne par point, jour et paramètre
SELECT f.id_point, f.d, v.code, v.valeur
INTO #Vrai
FROM #Fond f
CROSS APPLY (SELECT
    IIF(f.res = 1, 3.0 + 0.05 * f.ruiss_lent + 0.06 * f.chla, 2.2 + 0.006 * f.pk + 0.12 * f.ruiss) + 0.12 * ref.fn_Gauss(CONCAT(f.point, f.d, 'COT')) AS cot,
    POWER(CAST(10 AS FLOAT), 2.0 + IIF(f.pk > 30, 1.2 * EXP(-(f.pk - 30) / 60.0), 0) + 0.8 * LOG10(1 + f.ruiss)
          + 0.35 * ref.fn_Gauss(CONCAT(f.point, f.d, 'ECOLI'))) * IIF(f.res = 1, 0.5, 1) AS ecoli,
    f.chla * IIF(f.res = 1 AND f.tw > 23, 0.28, 0.06) * EXP(0.15 * ref.fn_Gauss(CONCAT(f.point, f.d, 'PHYCO'))) AS phyco) b
CROSS APPLY (VALUES
    ('TEMP',  f.tw),
    ('PH',    IIF(f.res = 1, 8.1 + 0.02 * f.chla, 7.9 - 0.0005 * f.pk) + 0.06 * ref.fn_Gauss(CONCAT(f.point, f.d, 'PH'))),
    ('COND',  IIF(f.res = 1, 900 / (1 + 0.02 * f.ruiss_lent),
                  (520 + 1.6 * f.pk) / (1 + 0.02 * f.ruiss) + IIF(f.pk > 75, 250 * EXP(-(f.pk - 75) / 140.0), 0) / f.dil)
              + 10 * ref.fn_Gauss(CONCAT(f.point, f.d, 'COND'))),
    ('TURB',  IIF(f.res = 1, (2 + 2.0 * POWER(f.ruiss_lent, 1.1)) * IIF(f.pk = 200, 1.05, 1.0), 3 + 0.015 * f.pk + 1.8 * POWER(f.ruiss, 1.15))
              * EXP(0.10 * ref.fn_Gauss(CONCAT(f.point, f.d, 'TURB')))),
    ('O2',    IIF(f.res = 1, f.o2sat * 0.97 + 0.06 * f.chla, f.o2sat * (0.94 - 0.0003 * f.pk)) + 0.2 * ref.fn_Gauss(CONCAT(f.point, f.d, 'O2'))),
    ('NO3',   IIF(f.res = 1, 6 + 0.25 * f.ruiss_lent * (0.5 + f.fert), 2.5 + 0.02 * f.pk + IIF(f.pk > 120, 4 + 0.6 * f.ruiss * f.fert, 0))
              + 0.3 * ref.fn_Gauss(CONCAT(f.point, f.d, 'NO3'))),
    ('NH4',   IIF(f.res = 1, 0.05 + 0.008 * f.ruiss_lent, 0.04 + IIF(f.pk > 30, 0.25 * EXP(-(f.pk - 30) / 140.0) / f.dil, 0))
              + 0.012 * ABS(ref.fn_Gauss(CONCAT(f.point, f.d, 'NH4')))),
    ('COT',   b.cot),
    ('CHLA',  f.chla),
    ('PHYCO', b.phyco),
    ('DBO5',  (1.0 + 0.3 * b.cot) * EXP(0.10 * ref.fn_Gauss(CONCAT(f.point, f.d, 'DBO5')))),
    ('DCO',   6 + 2.5 * b.cot + 1.5 * ref.fn_Gauss(CONCAT(f.point, f.d, 'DCO'))),
    ('PTOT',  0.04 + 0.0004 * f.pk + IIF(f.pk > 120, 0.015 * f.ruiss * f.fert, 0) + IIF(f.res = 1, 0.02 + 0.004 * f.ruiss_lent, 0)),
    ('CYANO', b.phyco * 2500 * EXP(0.2 * ref.fn_Gauss(CONCAT(f.point, f.d, 'CYANO')))),
    ('MCLR',  IIF(b.phyco > 3, 0.06 * POWER(b.phyco, 1.4), 0.05) * EXP(0.2 * ref.fn_Gauss(CONCAT(f.point, f.d, 'MCLR')))),
    ('ECOLI', b.ecoli),
    ('COLIT', b.ecoli * 4 * EXP(0.2 * ref.fn_Gauss(CONCAT(f.point, f.d, 'COLIT')))),
    ('ENTERO',b.ecoli * 0.25 * EXP(0.2 * ref.fn_Gauss(CONCAT(f.point, f.d, 'ENTERO')))),
    ('PB',    1.2 + 0.25 * ABS(ref.fn_Gauss(CONCAT(f.point, f.d, 'PB'))) + IIF(f.pk > 82, 1.5 * EXP(-(f.pk - 82) / 140.0), 0)),
    ('CD',    0.12 + 0.04 * ABS(ref.fn_Gauss(CONCAT(f.point, f.d, 'CD')))),
    ('CR',    2.5 + IIF(f.pk > 75, 6 * EXP(-(f.pk - 75) / 140.0), 0) + 0.4 * ABS(ref.fn_Gauss(CONCAT(f.point, f.d, 'CR')))),
    ('AS',    GREATEST(2.5 + 0.4 * ref.fn_Gauss(CONCAT(f.point, f.d, 'AS')), 0.6)),
    ('PEST',  0.03 + IIF(f.pk > 120, 0.05 * f.ruiss * f.fert, 0) + IIF(f.res = 1, 0.03 * f.ruiss_lent * (0.3 + f.fert) / 3, 0)
              + 0.01 * ABS(ref.fn_Gauss(CONCAT(f.point, f.d, 'PEST')))),
    ('PFAS',  0.003 + IIF(f.pk > 82, 0.012 * EXP(-(f.pk - 82) / 140.0), 0) + 0.001 * ABS(ref.fn_Gauss(CONCAT(f.point, f.d, 'PFAS'))))
) v(code, valeur);
CREATE UNIQUE CLUSTERED INDEX IX_Vrai ON #Vrai (id_point, d, code);

-- 3d. ajout des panaches (dilués par le débit du jour), puis bornes physiques
UPDATE v SET valeur = v.valeur + e.inc / j.dil
FROM #Vrai v JOIN #Eff e ON e.id_point = v.id_point AND e.d = v.d AND e.code = v.code JOIN #J j ON j.d = v.d;
UPDATE #Vrai SET valeur = CASE code WHEN 'O2' THEN GREATEST(valeur, 0.5) WHEN 'PH' THEN LEAST(GREATEST(valeur, 4.5), 10.5)
                                    WHEN 'TEMP' THEN valeur ELSE GREATEST(valeur, 0) END;

-- 3e. format large des grandeurs mesurées par les sondes
SELECT id_point, d,
       MAX(IIF(code = 'TEMP', valeur, NULL)) AS temp, MAX(IIF(code = 'PH', valeur, NULL)) AS ph,
       MAX(IIF(code = 'COND', valeur, NULL)) AS cond, MAX(IIF(code = 'TURB', valeur, NULL)) AS turb,
       MAX(IIF(code = 'O2', valeur, NULL)) AS o2, MAX(IIF(code = 'NO3', valeur, NULL)) AS no3,
       MAX(IIF(code = 'NH4', valeur, NULL)) AS nh4, MAX(IIF(code = 'COT', valeur, NULL)) AS cot,
       MAX(IIF(code = 'CHLA', valeur, NULL)) AS chla, MAX(IIF(code = 'PHYCO', valeur, NULL)) AS phyco,
       MAX(IIF(code = 'PEST', valeur, NULL)) AS pest, MAX(IIF(code = 'PB', valeur, NULL)) AS pb,
       MAX(IIF(code = 'CD', valeur, NULL)) AS cd, MAX(IIF(code = 'CR', valeur, NULL)) AS cr,
       MAX(IIF(code = 'PFAS', valeur, NULL)) AS pfas, MAX(IIF(code = 'MCLR', valeur, NULL)) AS mclr,
       MAX(IIF(code = 'AS', valeur, NULL)) AS as_
INTO #Large FROM #Vrai GROUP BY id_point, d;
CREATE UNIQUE CLUSTERED INDEX IX_Large ON #Large (id_point, d);
PRINT N'10.3 — Qualité de l''eau simulée aux points de surface.';
GO

/* =====================================================================================
   4. SONDES EN CONTINU (avec défauts réalistes)
   ===================================================================================== */
DECLARE @debut DATE = (SELECT MIN(date_jour) FROM ref.Calendrier);
DECLARE @fige_debut DATE = DATEADD(DAY, 330, @debut), @fige_fin DATE = DATEADD(DAY, 338, @debut);
DECLARE @id_fige INT = (SELECT id_point FROM terrain.Point_Surveillance WHERE code = 'OER-AVAL-AGRI');

INSERT INTO mesure.Mesure_Sonde (id_point, date_mesure, temperature_c, ph, conductivite_us, turbidite_ntu, oxygene_mg_l,
                                 nitrates_mg_l, ammonium_mg_l, cot_mg_l, chlorophylle_ug_l, phycocyanine_ug_l)
SELECT l.id_point, l.d,
       IIF(t.muet = 1, NULL, CAST(l.temp AS DECIMAL(4,1))),
       IIF(t.muet = 1, NULL, CAST(IIF(ref.fn_Alea(CONCAT('aberrant', p.code, l.d)) < 0.0015, 13.2, l.ph) AS DECIMAL(4,2))),
       IIF(t.muet = 1, NULL, CAST(IIF(l.id_point = @id_fige AND l.d BETWEEN @fige_debut AND @fige_fin, f.cond, l.cond) AS DECIMAL(7,1))),
       IIF(t.muet = 1, NULL, CAST(l.turb * EXP(0.03 * ref.fn_Gauss(CONCAT('s', p.code, l.d, 'TURB'))) AS DECIMAL(7,2))),
       IIF(t.muet = 1, NULL, CAST(l.o2 AS DECIMAL(5,2))),
       IIF(t.muet = 1 OR ref.fn_Alea(CONCAT('no3_absent', p.code, l.d)) < 0.02, NULL, CAST(l.no3 * 1.03 AS DECIMAL(6,2))),     -- léger biais de l'analyseur
       IIF(t.muet = 1, NULL, CAST(l.nh4 AS DECIMAL(6,3))),
       IIF(t.muet = 1, NULL, CAST(l.cot * 0.95 AS DECIMAL(5,2))),
       IIF(t.muet = 1, NULL, CAST(l.chla AS DECIMAL(6,1))),
       IIF(t.muet = 1, NULL, CAST(l.phyco AS DECIMAL(6,2)))
FROM #Large l
JOIN terrain.Point_Surveillance p ON p.id_point = l.id_point AND p.sonde_continue = 1
CROSS APPLY (SELECT IIF(ref.fn_Alea(CONCAT('trou', p.code, l.d)) < 0.012
                        OR EXISTS (SELECT 1 FROM (VALUES (0), (1), (2)) k(k)
                                   WHERE ref.fn_Alea(CONCAT('panne_sonde', p.code, DATEADD(DAY, -k.k, l.d))) < 0.003), 1, 0) AS muet) t
OUTER APPLY (SELECT x.cond FROM #Large x WHERE x.id_point = @id_fige AND x.d = @fige_debut) f;
PRINT N'10.4 — Sondes chargées.';
GO

/* =====================================================================================
   5. EXPLOITATION DES STATIONS (5.2)
   ===================================================================================== */
-- eau des nappes : nitrates des forages F1, F2 et du Tadla (tendance, saison)
SELECT j.d, j.n,
       55 + 6 * SIN(2 * PI() * (j.jour_annee - 30) / 365.0) + 0.004 * j.n + 1.5 * ref.fn_Gauss(CONCAT('F1', j.d)) AS no3_f1,
       48 + 5 * SIN(2 * PI() * (j.jour_annee - 30) / 365.0) + 0.003 * j.n + 1.2 * ref.fn_Gauss(CONCAT('F2', j.d)) AS no3_f2,
       62 + 8 * SIN(2 * PI() * (j.jour_annee - 40) / 365.0) + 0.008 * j.n + 3.0 * ref.fn_Gauss(CONCAT('TAD', j.d)) AS no3_tadla
INTO #Nappe FROM #J j;

-- eau brute du jour, avec la veille (l'opérateur réagit aux valeurs de la veille pour le charbon actif)
DECLARE @captage INT = (SELECT id_point FROM terrain.Point_Surveillance WHERE code = 'CAPTAGE-OER');
SELECT 1 AS id_station, l.d, j.n, j.jour_annee, l.turb, l.ph, l.temp, l.cot, l.nh4, l.no3, l.phyco, l.pest,
       LAG(l.pest, 1, l.pest) OVER (ORDER BY l.d) AS pest_veille, LAG(l.phyco, 1, l.phyco) OVER (ORDER BY l.d) AS phyco_veille,
       -- demande en chlore de la veille, que l'opérateur déduit de la dose et du résiduel mesurés hier
       0.3 + 0.35 * 0.67 * LAG(l.cot, 1, l.cot) OVER (ORDER BY l.d) + 2.5 * LAG(l.nh4, 1, l.nh4) OVER (ORDER BY l.d)
           + 0.02 * LAG(l.temp, 1, l.temp) OVER (ORDER BY l.d) AS demande_veille
INTO #Brute
FROM #Large l JOIN #J j ON j.d = l.d WHERE l.id_point = @captage
UNION ALL
SELECT 2, n.d, n.n, j.jour_annee, 0.35 + 0.1 * ABS(ref.fn_Gauss(CONCAT('nturb', n.d))), 7.3, 19.5 + 0.3 * ref.fn_Gauss(CONCAT('ntemp', n.d)),
       0.8, 0.02, (n.no3_f1 + n.no3_f2) / 2, 0, 0.03, 0.03, 0, 1.0
FROM #Nappe n JOIN #J j ON j.d = n.d;

-- doses de l'opérateur : consigne + marge de sécurité ; chlore corrigé d'après le résiduel de la veille ;
-- 12 % des jours sont des essais (plage plus large), ce qui enrichit l'apprentissage du modèle de procédé
SELECT b.*, CAST(v.volume AS INT) AS volume, d.coag, d.cap, d.cl, d.denit, r.essai
INTO #Doses
FROM #Brute b
CROSS APPLY (SELECT IIF(b.id_station = 1, 175000 + 45000 * GREATEST(SIN(2 * PI() * (b.jour_annee - 100) / 365.0), 0),
                                          26000 + 3000 * GREATEST(SIN(2 * PI() * (b.jour_annee - 100) / 365.0), 0))
                    * EXP(0.03 * ref.fn_Gauss(CONCAT('vol', b.id_station, b.d))) AS volume) v
CROSS APPLY (SELECT ref.fn_Alea(CONCAT('essai', b.id_station, b.d)) AS ue, ref.fn_Alea(CONCAT('essai2', b.id_station, b.d)) AS u2,
                    ref.fn_Gauss(CONCAT('gdose', b.id_station, b.d)) AS g, ref.fn_Gauss(CONCAT('gcl', b.id_station, b.d)) AS gcl) a
CROSS APPLY (SELECT IIF(a.ue < 0.12, 1, 0) AS essai, 9 + 0.18 * b.turb + 1.0 * b.cot AS coag_regle) r
CROSS APPLY (SELECT
    CAST(IIF(b.id_station = 2, 0, IIF(r.essai = 1, r.coag_regle * (0.75 + 0.6 * a.u2), r.coag_regle * 1.15 * EXP(0.07 * a.g))) AS DECIMAL(5,1)) AS coag,
    CAST(IIF(b.id_station = 2, 0, IIF(r.essai = 1, CHOOSE(1 + FLOOR(a.u2 * 4), 0, 10, 20, 30), IIF(b.pest_veille > 0.35 OR b.phyco_veille > 6, 20, 0))) AS DECIMAL(5,1)) AS cap,
    CAST(IIF(b.id_station = 2, 1.4 + 0.08 * a.gcl,
             IIF(r.essai = 1, b.demande_veille + 0.3 + 0.8 * ref.fn_Alea(CONCAT('essai3', b.d)), b.demande_veille + 0.6 + 0.12 * a.gcl)) AS DECIMAL(4,2)) AS cl,
    CAST(IIF(b.id_station = 2, GREATEST(45 + 3 * a.g, 0), 0) AS DECIMAL(5,1)) AS denit) d;

INSERT INTO traitement.Exploitation (id_station, date_exploitation, volume_produit_m3, turbidite_brute, ph_brut, temperature_c, cot_brut,
        ammonium_brut, nitrates_brut, phycocyanine_brute, pesticides_brut_ug_l, dose_coagulant_mg_l, dose_cap_mg_l, dose_chlore_mg_l,
        taux_denitratation_pct, turbidite_traitee, cot_traite, chlore_residuel_mg_l, aluminium_ug_l, thm_ug_l, nitrates_traite,
        pesticides_traite_ug_l, ecoli_traite, energie_kwh, cout_reactifs_dh, mode_pilotage)
SELECT x.id_station, x.d, x.volume, CAST(x.turb AS DECIMAL(7,2)), CAST(x.ph AS DECIMAL(4,2)), CAST(x.temp AS DECIMAL(4,1)), CAST(x.cot AS DECIMAL(5,2)),
       CAST(x.nh4 AS DECIMAL(6,3)), CAST(x.no3 AS DECIMAL(6,2)), CAST(x.phyco AS DECIMAL(6,2)), CAST(x.pest AS DECIMAL(6,3)),
       x.coag, x.cap, x.cl, x.denit,
       CAST(m.turbidite_traitee * EXP(0.05 * ref.fn_Gauss(CONCAT('oturb', x.id_station, x.d))) AS DECIMAL(5,2)),
       m.cot_traite,
       CAST(GREATEST(m.chlore_residuel + 0.03 * ref.fn_Gauss(CONCAT('ocl', x.id_station, x.d)), 0) AS DECIMAL(4,2)),
       CAST(m.aluminium * EXP(0.05 * ref.fn_Gauss(CONCAT('oal', x.id_station, x.d))) AS DECIMAL(6,1)),
       CAST(m.thm * EXP(0.05 * ref.fn_Gauss(CONCAT('othm', x.id_station, x.d))) AS DECIMAL(6,1)),
       CAST(m.nitrates_traite * (1 + 0.01 * ref.fn_Gauss(CONCAT('ono3', x.id_station, x.d))) AS DECIMAL(6,2)),
       CAST(m.pesticides_traite * EXP(0.08 * ref.fn_Gauss(CONCAT('opest', x.id_station, x.d))) AS DECIMAL(6,3)),
       m.ecoli_traite,
       CAST(m.energie_kwh_m3 * x.volume * EXP(0.03 * ref.fn_Gauss(CONCAT('okwh', x.id_station, x.d))) AS INT),
       CAST((x.coag * 2.80 + x.cap * 22.0 + x.cl * 9.50) / 1000.0 * x.volume + 0.9 * 0.25 * x.denit / 100 * x.volume AS DECIMAL(10,2)),
       'OPERATEUR'
FROM #Doses x
CROSS APPLY traitement.fn_ModeleProcede(x.turb, x.cot, x.nh4, x.temp, x.pest, x.no3, x.coag, x.cap, x.cl, x.denit) m;
PRINT N'10.5 — Exploitation des stations générée.';
GO

/* =====================================================================================
   6. RÉSEAU DE DISTRIBUTION
   ===================================================================================== */
INSERT INTO reseau.Mesure_Reseau (id_secteur, date_mesure, chlore_residuel_mg_l, turbidite_ntu, plaintes_gout_odeur)
SELECT se.id_secteur, DATEADD(DAY, 1, mix.d),
       CAST(GREATEST(reseau.fn_ChloreApresSejour(mix.cl, r.temps_sejour_h + ex.h, mix.temp)
                     * EXP(0.06 * ref.fn_Gauss(CONCAT('rcl', se.code, mix.d))), 0) AS DECIMAL(4,2)),
       CAST(mix.turb + 0.05 + 0.04 * ABS(ref.fn_Gauss(CONCAT('rturb', se.code, mix.d))) AS DECIMAL(5,2)),
       IIF(mix.cl > 1.0, 1 + FLOOR(3 * ref.fn_Alea(CONCAT('pl1', se.code, mix.d))), 0)
       + IIF(mix.phyco > 5, 2 + FLOOR(5 * ref.fn_Alea(CONCAT('pl2', se.code, mix.d))), 0)
       + IIF(ref.fn_Alea(CONCAT('pl3', se.code, mix.d)) < 0.08, 1, 0)
FROM reseau.Secteur se
JOIN reseau.Reservoir r ON r.id_reservoir = se.id_reservoir
CROSS APPLY (SELECT CASE se.code WHEN 'SECT-A' THEN 4 WHEN 'SECT-B' THEN 10 WHEN 'SECT-C' THEN 6 ELSE 14 END AS h) ex
CROSS APPLY (SELECT e.date_exploitation AS d,
                    SUM(a.part_pct * CAST(e.chlore_residuel_mg_l AS FLOAT)) / SUM(a.part_pct) AS cl,
                    SUM(a.part_pct * CAST(e.temperature_c AS FLOAT)) / SUM(a.part_pct) AS temp,
                    SUM(a.part_pct * CAST(e.turbidite_traitee AS FLOAT)) / SUM(a.part_pct) AS turb,
                    MAX(IIF(e.id_station = 1, CAST(e.phycocyanine_brute AS FLOAT), 0)) AS phyco
             FROM reseau.Alimentation a
             JOIN traitement.Exploitation e ON e.id_station = a.id_station
             WHERE a.id_reservoir = se.id_reservoir
             GROUP BY e.date_exploitation) mix
WHERE DATEADD(DAY, 1, mix.d) <= (SELECT MAX(date_jour) FROM ref.Calendrier);
PRINT N'10.6 — Réseau généré.';
GO

/* =====================================================================================
   7. LABORATOIRE
   ===================================================================================== */
DECLARE @debut DATE = (SELECT MIN(date_jour) FROM ref.Calendrier), @fin DATE = (SELECT MAX(date_jour) FROM ref.Calendrier);
DECLARE @v FLOAT = ref.fn_Parametre('VITESSE_PROPAGATION_KM_J');

-- 7a. calendrier des prélèvements : routine + prélèvements renforcés au passage des panaches
WITH routine AS (
    SELECT p.id_point, j.d, p.type_point
    FROM terrain.Point_Surveillance p CROSS JOIN #J j
    WHERE (p.type_point IN ('RIVIERE','RETENUE','CAPTAGE') AND j.n % 7 = 1)
       OR (p.code = 'PZ-TADLA' AND j.n % 28 = 5)
       OR (p.code IN ('PZ-BER-F1') AND j.n % 14 = 3)
       OR (p.code IN ('PZ-BER-F2') AND j.n % 14 = 4)
       OR (p.type_point = 'SORTIE_STATION' AND j.n % 7 = 2)
       OR (p.type_point = 'RESEAU' AND j.n % 7 = 3)
), renforce AS (
    SELECT DISTINCT p.id_point, DATEADD(DAY, CAST(ROUND((p.pk_km - s.pk_km) / @v, 0) AS INT) + 1, e.date_debut) AS d, p.type_point
    FROM mesure.Evenement_Simule e
    JOIN terrain.Source_Pollution s ON s.id_source = e.id_source
    CROSS APPLY (SELECT TOP (1) * FROM terrain.Point_Surveillance x WHERE x.pk_km > s.pk_km ORDER BY x.pk_km) p
    WHERE ref.fn_Alea(CONCAT('renfort', e.id_evenement)) < 0.6
)
INSERT INTO mesure.Prelevement (id_point, date_prelevement, laboratoire, preleveur, statut, date_resultat)
SELECT u.id_point, u.d,
       IIF(u.type_point = 'SORTIE_STATION', N'Laboratoire de la station', N'Laboratoire régional de la qualité'),
       CHOOSE(1 + FLOOR(4 * ref.fn_Alea(CONCAT('prel', u.id_point, u.d))), N'Samira Benali', N'Youssef Alaoui', N'Karim Essaidi', N'Nadia Lahlou'),
       IIF(u.d <= DATEADD(DAY, -2, @fin), 'VALIDE', 'EN_ATTENTE'),
       IIF(u.d <= DATEADD(DAY, -2, @fin), DATEADD(DAY, 2, u.d), NULL)
FROM (SELECT id_point, d, type_point FROM routine UNION SELECT id_point, d, type_point FROM renforce) u
WHERE u.d BETWEEN @debut AND @fin;

-- 7b. résultats : eaux de surface (valeur vraie + incertitude analytique)
SELECT pr.id_prelevement, pq.id_parametre, pq.limite_quantification AS lq, pq.famille,
       CASE WHEN pq.code = 'PH' THEN v.valeur + 0.05 * ref.fn_Gauss(CONCAT('lab', pr.id_prelevement, pq.code))
            WHEN pq.code = 'TEMP' THEN v.valeur + 0.2 * ref.fn_Gauss(CONCAT('lab', pr.id_prelevement, pq.code))
            WHEN pq.famille IN ('MICROBIOLOGIQUE','BIOLOGIQUE') THEN v.valeur * EXP(0.15 * ref.fn_Gauss(CONCAT('lab', pr.id_prelevement, pq.code)))
            ELSE v.valeur * EXP(0.04 * ref.fn_Gauss(CONCAT('lab', pr.id_prelevement, pq.code))) END AS valeur
INTO #Res
FROM mesure.Prelevement pr
JOIN #Vrai v ON v.id_point = pr.id_point AND v.d = pr.date_prelevement
JOIN ref.Parametre_Qualite pq ON pq.code = v.code
WHERE v.code <> 'PHYCO';

-- nappes
INSERT INTO #Res
SELECT pr.id_prelevement, pq.id_parametre, pq.limite_quantification, pq.famille, x.valeur
FROM mesure.Prelevement pr
JOIN terrain.Point_Surveillance p ON p.id_point = pr.id_point AND p.type_point = 'PIEZOMETRE'
JOIN #Nappe n ON n.d = pr.date_prelevement
CROSS APPLY (VALUES
    ('TEMP', 19.5 + 0.3 * ref.fn_Gauss(CONCAT('nz', pr.id_prelevement, 'T'))), ('PH', 7.3 + 0.05 * ref.fn_Gauss(CONCAT('nz', pr.id_prelevement, 'PH'))),
    ('COND', IIF(p.code = 'PZ-TADLA', 1750, 1450) + 40 * ref.fn_Gauss(CONCAT('nz', pr.id_prelevement, 'C'))),
    ('TURB', 0.4 + 0.1 * ABS(ref.fn_Gauss(CONCAT('nz', pr.id_prelevement, 'TU')))),
    ('NO3', CASE p.code WHEN 'PZ-TADLA' THEN n.no3_tadla WHEN 'PZ-BER-F1' THEN n.no3_f1 ELSE n.no3_f2 END),
    ('NH4', 0.02), ('COT', 0.8 + 0.1 * ref.fn_Gauss(CONCAT('nz', pr.id_prelevement, 'COT'))),
    ('ECOLI', IIF(ref.fn_Alea(CONCAT('nzE', pr.id_prelevement)) < 0.03, 2, 0)),
    ('COLIT', IIF(ref.fn_Alea(CONCAT('nzE', pr.id_prelevement)) < 0.06, 3, 0)),
    ('PEST', IIF(p.code = 'PZ-TADLA', 0.12, 0.03) * EXP(0.3 * ref.fn_Gauss(CONCAT('nz', pr.id_prelevement, 'PE')))),
    ('AS', 4 + 0.5 * ref.fn_Gauss(CONCAT('nz', pr.id_prelevement, 'AS'))), ('PB', 0.6), ('CD', 0.1), ('CR', 2.0),
    ('PFAS', 0.002)
) x(code, valeur)
JOIN ref.Parametre_Qualite pq ON pq.code = x.code;

-- sorties de station (eau produite du jour)
DECLARE @captage INT = (SELECT id_point FROM terrain.Point_Surveillance WHERE code = 'CAPTAGE-OER');
INSERT INTO #Res
SELECT pr.id_prelevement, pq.id_parametre, pq.limite_quantification, pq.famille, x.valeur
FROM mesure.Prelevement pr
JOIN terrain.Point_Surveillance p ON p.id_point = pr.id_point AND p.type_point = 'SORTIE_STATION'
JOIN traitement.Exploitation e ON e.id_station = p.id_station AND e.date_exploitation = pr.date_prelevement
LEFT JOIN #Large c ON c.id_point = @captage AND c.d = pr.date_prelevement AND p.id_station = 1
CROSS APPLY (SELECT ref.fn_Gauss(CONCAT('so', pr.id_prelevement)) AS g, ref.fn_Alea(CONCAT('soU', pr.id_prelevement)) AS u) a
CROSS APPLY (VALUES
    ('TURB', CAST(e.turbidite_traitee AS FLOAT) * EXP(0.05 * a.g)), ('PH', 7.6 + 0.05 * a.g),
    ('COND', CAST(IIF(p.id_station = 1, 920, 1450) AS FLOAT) * (1 + 0.02 * a.g)),
    ('NO3', CAST(e.nitrates_traite AS FLOAT)), ('NH4', 0.02),
    ('ECOLI', CAST(e.ecoli_traite AS FLOAT)), ('COLIT', CAST(e.ecoli_traite AS FLOAT) * 3 + IIF(a.u < 0.01, 1, 0)),
    ('ENTERO', IIF(e.ecoli_traite > 0, 1, 0)),
    ('CL2', CAST(e.chlore_residuel_mg_l AS FLOAT) * (1 + 0.04 * a.g)), ('AL', CAST(e.aluminium_ug_l AS FLOAT)),
    ('THM', CAST(e.thm_ug_l AS FLOAT)), ('PEST', CAST(e.pesticides_traite_ug_l AS FLOAT)),
    ('PB', COALESCE(c.pb * 0.25, 0.5) + 0.3), ('CD', COALESCE(c.cd * 0.3, 0.1)), ('CR', COALESCE(c.cr * 0.3, 2.0)),
    ('AS', COALESCE(c.as_ * 0.5, 4.0)), ('PFAS', COALESCE(c.pfas * 0.8 * EXP(-CAST(e.dose_cap_mg_l AS FLOAT) / 40), 0.002)),
    ('MCLR', COALESCE(c.mclr * 0.3 * EXP(-CAST(e.dose_cap_mg_l AS FLOAT) / 10), 0.05))
) x(code, valeur)
JOIN ref.Parametre_Qualite pq ON pq.code = x.code;

-- robinets témoins du réseau
INSERT INTO #Res
SELECT pr.id_prelevement, pq.id_parametre, pq.limite_quantification, pq.famille, x.valeur
FROM mesure.Prelevement pr
JOIN terrain.Point_Surveillance p ON p.id_point = pr.id_point AND p.type_point = 'RESEAU'
JOIN reseau.Mesure_Reseau m ON m.id_secteur = p.id_secteur AND m.date_mesure = pr.date_prelevement
JOIN reseau.Secteur se ON se.id_secteur = p.id_secteur
CROSS APPLY (SELECT AVG(CAST(e.thm_ug_l AS FLOAT)) AS thm, AVG(CAST(e.nitrates_traite AS FLOAT)) AS no3
             FROM reseau.Alimentation al JOIN traitement.Exploitation e ON e.id_station = al.id_station
             WHERE al.id_reservoir = se.id_reservoir AND e.date_exploitation = DATEADD(DAY, -1, pr.date_prelevement)) s
CROSS APPLY (SELECT ref.fn_Gauss(CONCAT('rs', pr.id_prelevement)) AS g, ref.fn_Alea(CONCAT('rsU', pr.id_prelevement)) AS u,
                    ref.fn_Alea(CONCAT('rsP', pr.id_prelevement)) AS up) a
CROSS APPLY (VALUES
    ('CL2', CAST(m.chlore_residuel_mg_l AS FLOAT)), ('TURB', CAST(m.turbidite_ntu AS FLOAT)), ('PH', 7.7 + 0.05 * a.g),
    ('COND', 1050 * (1 + 0.03 * a.g)), ('NO3', COALESCE(s.no3, 20)),
    ('ECOLI', IIF(m.chlore_residuel_mg_l < 0.1 AND a.u < 0.4, 2 + FLOOR(6 * a.up), 0)),
    ('COLIT', IIF(m.chlore_residuel_mg_l < 0.1 AND a.u < 0.4, 6 + FLOOR(10 * a.up), IIF(a.u > 0.98, 1, 0))),
    ('ENTERO', 0), ('THM', COALESCE(s.thm, 30) * 1.25 * EXP(0.05 * a.g)),
    ('PB', 1 + IIF(a.up < 0.03, 12, 0))                     -- quelques branchements anciens en plomb
) x(code, valeur)
JOIN ref.Parametre_Qualite pq ON pq.code = x.code;

-- 7c. insertion : sous la limite de quantification -> LQ/2 et indicateur sous_lq (le déclencheur calcule conformité et classe)
INSERT INTO mesure.Resultat_Analyse (id_prelevement, id_parametre, valeur, sous_lq)
SELECT id_prelevement, id_parametre,
       ROUND(IIF(lq IS NOT NULL AND valeur < lq, IIF(famille = 'MICROBIOLOGIQUE', 0, lq / 2), valeur), 4),
       IIF(lq IS NOT NULL AND valeur < lq, 1, 0)
FROM #Res;
PRINT CONCAT(N'10.7 — ', @@ROWCOUNT, N' résultats de laboratoire générés.');
GO

/* =====================================================================================
   8. ÉQUIPEMENTS : capteurs, dégradation avant panne, colmatage des filtres
   ===================================================================================== */
DECLARE @debut DATE = (SELECT MIN(date_jour) FROM ref.Calendrier);
DECLARE @nb INT = (SELECT COUNT(*) FROM ref.Calendrier);

INSERT INTO traitement.Panne (id_equipement, date_panne, duree_arret_h, type_panne, description)
SELECT eq.id_equipement, DATEADD(DAY, p.jour, @debut), p.duree, p.type_panne, p.description
FROM (VALUES
    ('P-EXH-1', 140, 36, N'Roulement dégradé', N'Usure du roulement côté accouplement, remplacement'),
    ('P-EXH-1', 520, 20, N'Désalignement', N'Désalignement moteur-pompe après intervention'),
    ('P-EXH-1', 705, 30, N'Roulement dégradé', N'Écaillage du roulement, vibration élevée'),
    ('P-EXH-2', 300, 48, N'Cavitation', N'Érosion de la roue par cavitation (niveau bas de la retenue)'),
    ('P-REF-1', 410, 24, N'Garniture mécanique', N'Fuite à la garniture mécanique'),
    ('P-REF-2', 650, 30, N'Roulement dégradé', N'Échauffement et vibration du palier'),
    ('DOS-CL-1', 230, 12, N'Membrane de pompe doseuse', N'Rupture de membrane : débit de chlore insuffisant'),
    ('DOS-CL-1', 690, 10, N'Membrane de pompe doseuse', N'Membrane fissurée, perte de débit progressive'),
    ('DOS-AL-1', 470, 14, N'Clapet encrassé', N'Clapet d''aspiration encrassé'),
    ('P-FOR-1', 360, 40, N'Moteur immergé', N'Isolement moteur dégradé'),
    ('P-FOR-1', 680, 36, N'Roulement dégradé', N'Usure du palier de butée'),
    ('P-FOR-2', 610, 30, N'Cavitation', N'Baisse du niveau de la nappe, cavitation'),
    ('DOS-CL-2', 560, 10, N'Membrane de pompe doseuse', N'Usure de membrane')
) p(code, jour, duree, type_panne, description)
JOIN traitement.Equipement eq ON eq.code = p.code
WHERE p.jour < @nb;

SELECT pa.id_equipement, pa.date_panne, pa.duree_arret_h,
       DATEADD(DAY, -(12 + FLOOR(12 * ref.fn_Alea(CONCAT('degr', pa.id_panne)))), pa.date_panne) AS debut_degradation
INTO #Pannes FROM traitement.Panne pa;

-- sévérité de la dégradation : croît de 0 à 1 (quadratiquement) jusqu'à la veille de la panne
SELECT p.id_equipement, DATEADD(DAY, k.k, p.debut_degradation) AS d,
       POWER((k.k + 1.0) / DATEDIFF(DAY, p.debut_degradation, p.date_panne), 2) AS r
INTO #Degr
FROM #Pannes p JOIN #K k ON k.k < DATEDIFF(DAY, p.debut_degradation, p.date_panne);

INSERT INTO traitement.Mesure_Equipement (id_equipement, date_mesure, vibration_mm_s, temperature_palier_c, courant_a, debit_m3h, perte_charge_m, heures_marche)
SELECT eq.id_equipement, j.d,
       IIF(h.heures = 0 OR eq.type_equipement <> 'POMPE' OR t.trou = 1, NULL,
           CAST((1.5 + 0.045 * (2026 - eq.annee_mise_service)) * IIF(r.apres_panne = 1, 0.9, 1) + 0.12 * g.g1 + 4.8 * r.r AS DECIMAL(5,2))),
       IIF(h.heures = 0 OR eq.type_equipement = 'FILTRE' OR t.trou = 1, NULL,
           CAST(IIF(eq.type_equipement = 'POMPE', 41, 35) + 0.35 * (j.tair - 20) + 0.8 * g.g2 + IIF(eq.type_equipement = 'POMPE', 11, 8) * r.r AS DECIMAL(5,1))),
       IIF(h.heures = 0 OR eq.type_equipement = 'FILTRE' OR t.trou = 1, NULL,
           CAST(n.courant * vf.f * (1 + 0.012 * g.g3) * (1 + IIF(eq.type_equipement = 'POMPE', 0.07, 0.12) * r.r) AS DECIMAL(6,1))),
       IIF(h.heures = 0 OR t.trou = 1, NULL,
           CAST(IIF(eq.type_equipement = 'FILTRE', vol.volume / 4.0 / 24, n.debit * vf.f) * (1 + 0.01 * g.g4)
                * (1 - IIF(eq.type_equipement = 'POMPE_DOSEUSE', 0.30, 0.06) * r.r) AS DECIMAL(7,1))),
       IIF(eq.type_equipement = 'FILTRE',
           CAST(0.35 + (0.2 + 0.003 * vol.turb) * IIF(eq.code = 'FILTRE-3' AND j.n >= @nb - 60, 1.7, 1.0)
                       * ((j.n + eq.id_equipement) % IIF(eq.code IN ('FILTRE-1','FILTRE-2'), 8, 9)) AS DECIMAL(4,2)), NULL),
       h.heures
FROM traitement.Equipement eq
CROSS JOIN #J j
CROSS APPLY (SELECT ref.fn_Gauss(CONCAT('eq1', eq.code, j.d)) AS g1, ref.fn_Gauss(CONCAT('eq2', eq.code, j.d)) AS g2,
                    ref.fn_Gauss(CONCAT('eq3', eq.code, j.d)) AS g3, ref.fn_Gauss(CONCAT('eq4', eq.code, j.d)) AS g4) g
CROSS APPLY (SELECT IIF(ref.fn_Alea(CONCAT('eqtrou', eq.code, j.d)) < 0.004, 1, 0) AS trou) t
CROSS APPLY (SELECT CASE WHEN eq.code LIKE 'P-EXH%' THEN 180 WHEN eq.code LIKE 'P-REF%' THEN 210 WHEN eq.code LIKE 'P-FOR%' THEN 95 ELSE 4.2 END AS courant,
                    CASE WHEN eq.code LIKE 'P-EXH%' THEN 2500 WHEN eq.code LIKE 'P-REF%' THEN 2600 WHEN eq.code LIKE 'P-FOR%' THEN 700
                         WHEN eq.code LIKE 'DOS-AL%' THEN 120 ELSE 60 END AS debit) n
CROSS APPLY (SELECT CAST(e.volume_produit_m3 AS FLOAT) AS volume, CAST(COALESCE(e.turbidite_brute, 1) AS FLOAT) AS turb
             FROM traitement.Exploitation e WHERE e.id_station = eq.id_station AND e.date_exploitation = j.d) vol
CROSS APPLY (SELECT vol.volume / IIF(eq.id_station = 1, 195000.0, 28000.0) AS f) vf
LEFT JOIN #Degr dg ON dg.id_equipement = eq.id_equipement AND dg.d = j.d
CROSS APPLY (SELECT COALESCE(dg.r, 0) AS r,
                    IIF(j.d > (SELECT MIN(p.date_panne) FROM #Pannes p WHERE p.id_equipement = eq.id_equipement), 1, 0) AS apres_panne) r
CROSS APPLY (SELECT CAST(COALESCE((SELECT TOP (1) IIF(j.d = p.date_panne, 24 - LEAST(p.duree_arret_h, 24), 24 - GREATEST(p.duree_arret_h - 24, 0))
                                   FROM #Pannes p WHERE p.id_equipement = eq.id_equipement AND j.d IN (p.date_panne, DATEADD(DAY, 1, p.date_panne))
                                   ORDER BY p.date_panne), IIF(eq.type_equipement = 'FILTRE', 23.5, 24)) AS DECIMAL(4,1)) AS heures) h;
PRINT N'10.8 — Équipements générés.';
GO

/* =====================================================================================
   9. FINALISATION
   ===================================================================================== */
DECLARE @debut DATE = (SELECT MIN(date_jour) FROM ref.Calendrier), @fin DATE = (SELECT MAX(date_jour) FROM ref.Calendrier);

-- données de sondes validées après 7 jours (sauf valeurs suspectes)
UPDATE mesure.Mesure_Sonde SET statut_donnee = 'VALIDE' WHERE statut_donnee = 'BRUTE' AND date_mesure <= DATEADD(DAY, -7, @fin);

-- historique des alertes de laboratoire et de production (les déclencheurs étaient en mode chargement)
INSERT INTO pilotage.Alerte (date_alerte, horodatage, categorie, niveau, origine, id_point, id_station, message, traitee)
SELECT COALESCE(r.date_resultat, r.date_prelevement), CAST(COALESCE(r.date_resultat, r.date_prelevement) AS DATETIME2(0)),
       IIF(r.usage = 'EAU_POTABLE', IIF(r.famille = 'MICROBIOLOGIQUE', 'MICROBIOLOGIE', 'NON_CONFORMITE'), 'DEPASSEMENT'),
       IIF(r.usage = 'EAU_POTABLE' AND (r.famille IN ('MICROBIOLOGIQUE','METAL') OR r.parametre IN ('NO3','PEST','MCLR')), 'Critique', 'Attention'),
       'LABO', r.id_point, p.id_station,
       CONCAT(r.nom_parametre, N' = ', FORMAT(r.valeur, 'G6'), N' ', r.unite, N' au point ', r.point,
              N' (limite ', COALESCE(FORMAT(r.norme_max, 'G6'), CONCAT(N'min ', FORMAT(r.norme_min, 'G6'))), N')'),
       IIF(r.date_prelevement < DATEADD(DAY, -10, @fin), 1, 0)
FROM mesure.v_Resultats r
JOIN terrain.Point_Surveillance p ON p.id_point = r.id_point
WHERE r.est_conforme = 0;

INSERT INTO pilotage.Alerte (date_alerte, horodatage, categorie, niveau, origine, id_station, message, traitee)
SELECT l.date_production, CAST(l.date_production AS DATETIME2(0)), 'TRAITEMENT', 'Critique', 'TRIGGER', l.id_station,
       CONCAT(N'Lot non conforme à ', st.code, N' le ', FORMAT(l.date_production, 'dd/MM/yyyy'), N' : ', l.motif_non_conformite),
       IIF(l.date_production < DATEADD(DAY, -10, @fin), 1, 0)
FROM traitement.Lot_Production l JOIN traitement.Station st ON st.id_station = l.id_station
WHERE l.conforme = 0;

-- évolution réglementaire : nouvelle limite PFAS (table temporelle -> historique des normes)
INSERT INTO ref.Norme (id_parametre, usage, valeur_min, valeur_max, reference)
SELECT id_parametre, 'EAU_POTABLE', NULL, 0.5, N'Valeur provisoire (PFAS totaux)' FROM ref.Parametre_Qualite WHERE code = 'PFAS';
UPDATE n SET valeur_max = 0.1, reference = N'UE 2020/2184 : somme de 20 PFAS'
FROM ref.Norme n JOIN ref.Parametre_Qualite p ON p.id_parametre = n.id_parametre WHERE p.code = 'PFAS' AND n.usage = 'EAU_POTABLE';

EXEC sys.sp_set_session_context @key = N'chargement_masse', @value = 0;

-- recommandations de la consigne pour toute la période (référence de l'optimisation)
DECLARE @n INT;
EXEC @n = traitement.sp_RecommanderDosageRegle @debut, @fin;
PRINT CONCAT(N'10.9 — ', @n, N' recommandations de la consigne calculées.');
GO

/* Rejeu des règles de surveillance sur l'historique (incidents, alertes, interventions).
   Le déploiement rejoue ensuite la période de test avec les scores des modèles d'IA. */
DECLARE @debut DATE = (SELECT DATEADD(DAY, 21, MIN(date_jour)) FROM ref.Calendrier), @fin DATE = (SELECT MAX(date_jour) FROM ref.Calendrier);
EXEC ia.sp_RejouerDetection @debut, @fin;
GO

SELECT 'Meteo' AS table_, COUNT(*) AS lignes FROM mesure.Meteo
UNION ALL SELECT 'Evenement_Simule', COUNT(*) FROM mesure.Evenement_Simule
UNION ALL SELECT 'Mesure_Sonde', COUNT(*) FROM mesure.Mesure_Sonde
UNION ALL SELECT 'Prelevement', COUNT(*) FROM mesure.Prelevement
UNION ALL SELECT 'Resultat_Analyse', COUNT(*) FROM mesure.Resultat_Analyse
UNION ALL SELECT 'Exploitation', COUNT(*) FROM traitement.Exploitation
UNION ALL SELECT 'Lot_Production', COUNT(*) FROM traitement.Lot_Production
UNION ALL SELECT 'Mesure_Equipement', COUNT(*) FROM traitement.Mesure_Equipement
UNION ALL SELECT 'Panne', COUNT(*) FROM traitement.Panne
UNION ALL SELECT 'Mesure_Reseau', COUNT(*) FROM reseau.Mesure_Reseau
UNION ALL SELECT 'Incident', COUNT(*) FROM pilotage.Incident
UNION ALL SELECT 'Alerte', COUNT(*) FROM pilotage.Alerte
UNION ALL SELECT 'Intervention', COUNT(*) FROM pilotage.Intervention
UNION ALL SELECT 'Notification', COUNT(*) FROM pilotage.Notification;
PRINT N'10 — Données générées.';
GO

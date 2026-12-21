/* =====================================================================================
   SIGIE — Fichier 02 : données de référence
   Les noms d'ouvrages sont réels ; les chiffres sont INDICATIFS (ordre de grandeur) et
   doivent être remplacés par les données officielles avant toute utilisation réelle.
   Les abonnés sont FICTIFS (générés).
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO

/* ---------- Régions et normales de pluie (mm / mois) ---------- */
INSERT INTO ref.Region (code, nom, population) VALUES
    ('CAS', N'Casablanca-Settat',    7700000),
    ('BMK', N'Béni Mellal-Khénifra', 2500000),
    ('SMA', N'Souss-Massa',          3000000);

INSERT INTO ref.Normale_Pluie (id_region, mois, pluie_normale_mm)
SELECT r.id_region, v.mois, v.mm
FROM (VALUES
    ('CAS', 1, 65), ('CAS', 2, 55), ('CAS', 3, 50), ('CAS', 4, 40), ('CAS', 5, 20), ('CAS', 6, 5),
    ('CAS', 7, 1),  ('CAS', 8, 1),  ('CAS', 9, 8),  ('CAS',10, 40), ('CAS',11, 75), ('CAS',12, 80),
    ('BMK', 1, 80), ('BMK', 2, 75), ('BMK', 3, 70), ('BMK', 4, 60), ('BMK', 5, 35), ('BMK', 6, 12),
    ('BMK', 7, 5),  ('BMK', 8, 6),  ('BMK', 9, 18), ('BMK',10, 50), ('BMK',11, 80), ('BMK',12, 85),
    ('SMA', 1, 45), ('SMA', 2, 35), ('SMA', 3, 30), ('SMA', 4, 15), ('SMA', 5, 5),  ('SMA', 6, 1),
    ('SMA', 7, 0),  ('SMA', 8, 1),  ('SMA', 9, 5),  ('SMA',10, 20), ('SMA',11, 40), ('SMA',12, 50)
) v(code, mois, mm)
JOIN ref.Region r ON r.code = v.code;

/* ---------- Calendrier 2023-2027 (CTE de nombres, sans boucle) ---------- */
WITH n AS (
    SELECT TOP (DATEDIFF(DAY, '20230101', '20271231') + 1)
           ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS i
    FROM sys.all_objects a CROSS JOIN sys.all_objects b
), d AS (
    SELECT DATEADD(DAY, i, CAST('20230101' AS DATE)) AS dt FROM n
)
INSERT INTO ref.Calendrier (date_jour, annee, mois, jour_semaine, est_weekend, saison)
SELECT dt, YEAR(dt), MONTH(dt),
       DATEDIFF(DAY, '19000101', dt) % 7,
       CASE WHEN DATEDIFF(DAY, '19000101', dt) % 7 >= 5 THEN 1 ELSE 0 END,
       CASE WHEN MONTH(dt) IN (12, 1, 2) THEN 'Hiver' WHEN MONTH(dt) IN (3, 4, 5) THEN 'Printemps'
            WHEN MONTH(dt) IN (6, 7, 8) THEN 'Ete' ELSE 'Automne' END
FROM d;

-- Fêtes nationales (dates fixes)
UPDATE c SET est_ferie = 1, libelle_ferie = f.libelle
FROM ref.Calendrier c
JOIN (VALUES (1, 1, N'Nouvel an'), (1, 11, N'Manifeste de l''Indépendance'), (1, 14, N'Nouvel an amazigh'),
             (5, 1, N'Fête du Travail'), (7, 30, N'Fête du Trône'), (8, 14, N'Oued Ed-Dahab'),
             (8, 20, N'Révolution du Roi et du Peuple'), (8, 21, N'Fête de la Jeunesse'),
             (11, 6, N'Marche Verte'), (11, 18, N'Fête de l''Indépendance')) f(mois, jour, libelle)
  ON c.mois = f.mois AND DAY(c.date_jour) = f.jour;

-- Fêtes religieuses (dates APPROXIMATIVES : elles dépendent de l'observation du croissant lunaire)
UPDATE c SET est_ferie = 1, libelle_ferie = f.libelle
FROM ref.Calendrier c
JOIN (VALUES ('20230421', N'Aïd al-Fitr'), ('20230628', N'Aïd al-Adha'),
             ('20240410', N'Aïd al-Fitr'), ('20240617', N'Aïd al-Adha'),
             ('20250331', N'Aïd al-Fitr'), ('20250607', N'Aïd al-Adha'), ('20250905', N'Aïd al-Mawlid'),
             ('20260320', N'Aïd al-Fitr'), ('20260527', N'Aïd al-Adha'), ('20260825', N'Aïd al-Mawlid'),
             ('20270310', N'Aïd al-Fitr'), ('20270516', N'Aïd al-Adha')) f(dt, libelle)
  ON c.date_jour = f.dt;

UPDATE c SET est_ramadan = 1
FROM ref.Calendrier c
JOIN (VALUES ('20230323', '20230420'), ('20240311', '20240409'), ('20250302', '20250330'),
             ('20260219', '20260319'), ('20270208', '20270309')) r(debut, fin)
  ON c.date_jour BETWEEN r.debut AND r.fin;

/* ---------- Paramètres métier (modifiables sans toucher au code) ---------- */
INSERT INTO ref.Parametre (cle, valeur, unite, description) VALUES
    ('SEUIL_CRUE_MM',                 50, N'mm',   N'Pluie en 24 h déclenchant une alerte crue'),
    ('SEUIL_CRUE_CRITIQUE_MM',        80, N'mm',   N'Pluie en 24 h déclenchant une alerte crue CRITIQUE'),
    ('SEUIL_SURCONSO_PCT',           120, N'%',    N'Consommation / quota déclenchant une alerte'),
    ('SEUIL_SURCONSO_CRITIQUE_PCT',  150, N'%',    N'Consommation / quota déclenchant une alerte critique'),
    ('TRANCHE_MORTE_PCT',              5, N'%',    N'Volume inutilisable au fond du barrage'),
    ('PLANCHER_URBAIN_PCT',            5, N'%',    N'Remplissage minimum pour allouer de l''eau potable'),
    ('AUTONOMIE_ALERTE_JOURS',       180, N'jours',N'Autonomie d''un barrage déclenchant une alerte'),
    ('AUTONOMIE_CRITIQUE_JOURS',      90, N'jours',N'Autonomie d''un barrage déclenchant une alerte critique'),
    ('SECHERESSE_MODEREE_PCT',        80, N'%',    N'Pluie 30 jours / normale : sécheresse modérée en dessous'),
    ('SECHERESSE_SEVERE_PCT',         50, N'%',    N'Pluie 30 jours / normale : sécheresse sévère en dessous'),
    ('NAPPE_BAISSE_ALERTE_M_AN',     0.5, N'm/an', N'Baisse annuelle de la nappe déclenchant une alerte'),
    ('RENDEMENT_CIBLE_PCT',           80, N'%',    N'Rendement de réseau visé (volume facturé / injecté)'),
    ('RENDEMENT_CRITIQUE_PCT',        70, N'%',    N'Rendement de réseau en dessous duquel on alerte'),
    ('STEP_SATURATION_PCT',           95, N'%',    N'Taux de charge d''une station d''épuration déclenchant une alerte'),
    ('REDEVANCE_FIXE_DH',              7, N'DH',   N'Redevance fixe mensuelle par abonné'),
    ('TVA_EAU_PCT',                    7, N'%',    N'TVA appliquée à la facture d''eau'),
    ('COUT_PRODUCTION_M3_DH',        4.5, N'DH',   N'Coût moyen de production d''un m³ (valorisation des pertes)'),
    ('SEUIL_RISQUE_QUALITE',         0.5, N'0-1',  N'Probabilité de contamination (IA) déclenchant une alerte'),
    -- bilan d'eau IWA et indice de fuites structurelles (ILI = pertes réelles / pertes inévitables)
    ('PERTES_APPARENTES_PCT',          3, N'%',    N'Pertes apparentes (sous-comptage, fraude) en % du volume facturé'),
    ('LONGUEUR_BRANCHEMENT_M',        10, N'm',    N'Longueur moyenne de conduite privée par branchement (Lp de la formule IWA)'),
    ('ILI_EXCELLENT',                1.5, N'-',    N'ILI de référence européen : en dessous, réseau très performant'),
    ('ILI_ACCEPTABLE',                 4, N'-',    N'Seuil du projet (paramétrable) : ILI acceptable en dessous'),
    ('ILI_FAIBLE',                     8, N'-',    N'Seuil du projet (paramétrable) : au-delà, réseau très dégradé'),
    -- SPI : approximation normale faute de 30 ans d'historique (à remplacer par l'ajustement gamma de l'OMM)
    ('SPI_CV_3MOIS',                0.45, N'-',    N'Coefficient de variation supposé de la pluie cumulée sur 3 mois'),
    -- gestion des barrages et transferts
    ('MARGE_DONNEUR_PCT',              3, N'pts',  N'Un barrage donneur doit rester au moins à sa courbe de gestion + cette marge'),
    ('HORIZON_TRANSFERT_JOURS',       30, N'jours',N'Durée sur laquelle un transfert proposé est étalé'),
    -- MLOps
    ('DERIVE_RATIO_ALERTE',          1.5, N'x',    N'Erreur récente / erreur de test au-delà de laquelle un modèle est déclaré en dérive'),
    ('COMPTEURS_CONTROLES_MAX',       25, N'nb',   N'Nombre maximal de contrôles de compteur ouverts par jour (priorisés par perte)'),
    -- v2.2 : agriculture (FAO-56)
    ('AMPLITUDE_THERMIQUE_C',         12, N'°C',   N'Écart Tmax - Tmin supposé (seule la température moyenne est mesurée) pour Hargreaves'),
    ('PLUIE_EFFICACE_COEF',          0.8, N'-',    N'Part de la pluie utile aux cultures (au-delà de 2 mm/jour)'),
    ('EFFICIENCE_GOUTTE_A_GOUTTE',   0.9, N'-',    N'Efficience d''application du goutte-à-goutte'),
    -- v2.2 : mix d'approvisionnement (coûts INDICATIFS, DH/m³)
    ('COUT_BARRAGE_DH_M3',           1.2, N'DH',   N'Coût de mobilisation de l''eau de barrage (traitement, transport)'),
    ('COUT_NAPPE_DH_M3',             1.8, N'DH',   N'Coût de pompage de l''eau souterraine'),
    ('COUT_REUTILISATION_DH_M3',     2.5, N'DH',   N'Coût de l''eau usée traitée réutilisée (traitement complémentaire)'),
    ('JOURS_SECURITE_BARRAGE',       365, N'jours',N'Le volume utile d''un barrage est réparti sur cet horizon (prélèvement soutenable)'),
    ('PART_REUTILISABLE',            0.8, N'-',    N'Part du volume épuré réellement réutilisable en irrigation'),
    -- v2.2 : crues, envasement
    ('SEUIL_REMPLISSAGE_CRUE_PCT',    97, N'%',    N'Remplissage projeté déclenchant un lâcher préventif'),
    ('HORIZON_CRUE_JOURS',             3, N'jours',N'Horizon de la projection des apports pour les lâchers préventifs'),
    ('TAUX_ENVASEMENT_NATIONAL_PCT', 0.5, N'%/an', N'Perte annuelle moyenne de capacité par envasement (≈ 0,5 %/an au Maroc selon plusieurs sources)'),
    -- v2.2 : tournées des équipes
    ('DUREE_FUITE_H',                  6, N'h',    N'Durée moyenne d''une recherche + réparation de fuite'),
    ('DUREE_QUALITE_H',                3, N'h',    N'Durée moyenne d''une intervention qualité (purge, rechloration)'),
    ('DUREE_COMPTEUR_H',               1, N'h',    N'Durée moyenne d''un contrôle de compteur'),
    ('DUREE_MAINTENANCE_H',            4, N'h',    N'Durée moyenne d''une maintenance'),
    ('VALEUR_SANITAIRE_DH',       100000, N'DH',   N'Valeur conventionnelle d''une intervention sanitaire (priorité absolue)'),
    -- v2.2 : énergie et carbone (facteurs INDICATIFS, à remplacer par les valeurs officielles)
    ('FACTEUR_CO2_KG_KWH',           0.7, N'kg/kWh',N'Facteur d''émission indicatif de l''électricité du réseau'),
    ('ENERGIE_NAPPE_KWH_M3',         0.5, N'kWh',  N'Énergie de pompage d''un m³ d''eau souterraine'),
    ('ENERGIE_BARRAGE_KWH_M3',       0.1, N'kWh',  N'Énergie de traitement et transport d''un m³ d''eau de barrage');

/* ---------- Stations météo, montagnes, barrages, nappes ---------- */
INSERT INTO hydro.Station_Meteo (nom, id_region, altitude_m, latitude, longitude)
SELECT v.nom, r.id_region, v.alt, v.lat, v.lon
FROM (VALUES
    (N'Casablanca-Anfa', 'CAS',   60, 33.5567, -7.6700), (N'Settat',    'CAS',  370, 33.0017, -7.6200),
    (N'Béni Mellal',     'BMK',  470, 32.3394, -6.3600), (N'Azilal',    'BMK', 1350, 31.9600, -6.5700),
    (N'Khénifra',        'BMK',  830, 32.9400, -5.6700), (N'Agadir',    'SMA',   20, 30.4200, -9.6000),
    (N'Taroudant',       'SMA',  250, 30.4700, -8.8800)
) v(nom, code, alt, lat, lon)
JOIN ref.Region r ON r.code = v.code;

INSERT INTO hydro.Montagne (nom, id_region, altitude_max_m, surface_bassin_km2)
SELECT v.nom, r.id_region, v.alt, v.surface
FROM (VALUES (N'Haut Atlas central', 'BMK', 4071, 1500), (N'Moyen Atlas', 'BMK', 3340, 2000),
             (N'Anti-Atlas', 'SMA', 2531, 1500)) v(nom, code, alt, surface)
JOIN ref.Region r ON r.code = v.code;

INSERT INTO hydro.Barrage (nom, id_region, id_montagne, oued, annee_mise_service, capacite_mm3, volume_actuel_mm3,
                           surface_bassin_km2, coef_ruissellement, seuil_alerte_pct, seuil_critique_pct)
SELECT v.nom, r.id_region, m.id_montagne, v.oued, v.annee, v.capacite, v.volume, v.bassin, v.coef, 40, 20
FROM (VALUES
    (N'Al Massira',           'CAS', N'Moyen Atlas',        N'Oum Er-Rbia', 1979, 2657, 900, 28500, 0.020),
    (N'Bin El Ouidane',       'BMK', N'Haut Atlas central', N'El Abid',     1953, 1215, 500,  6400, 0.030),
    (N'Youssef Ben Tachfine', 'SMA', N'Anti-Atlas',         N'Massa',       1972,  298,  62,  3800, 0.025)
) v(nom, code, montagne, oued, annee, capacite, volume, bassin, coef)
JOIN ref.Region r   ON r.code = v.code
JOIN hydro.Montagne m ON m.nom = v.montagne;

INSERT INTO hydro.Nappe (nom, id_region, superficie_km2, porosite_efficace, coef_infiltration,
                         profondeur_actuelle_m, profondeur_critique_m)
SELECT v.nom, r.id_region, v.sup, v.por, v.inf, v.prof, v.crit
FROM (VALUES (N'Nappe de la Chaouia', 'CAS', 1200, 0.040, 0.020, 28.0, 45.0),
             (N'Nappe du Tadla',      'BMK', 3600, 0.060, 0.020, 35.0, 55.0),
             (N'Nappe du Souss',      'SMA', 3000, 0.050, 0.015, 62.0, 80.0)) v(nom, code, sup, por, inf, prof, crit)
JOIN ref.Region r ON r.code = v.code;

/* ---------- Zones de consommation et leurs sources ---------- */
INSERT INTO distrib.Zone_Consommation (nom, id_region, type_zone, population, besoin_ref_m3_jour)
SELECT v.nom, r.id_region, v.type_zone, v.population, v.besoin
FROM (VALUES
    (N'Casablanca',                    'CAS', 'Urbaine',      4300000,  645000),
    (N'Périmètre irrigué Doukkala',    'CAS', 'Agricole',     NULL,     900000),
    (N'Béni Mellal',                   'BMK', 'Urbaine',       600000,   90000),
    (N'Périmètre irrigué Tadla',       'BMK', 'Agricole',     NULL,    1200000),
    (N'Grand Agadir',                  'SMA', 'Urbaine',      1000000,  150000),
    (N'Zone industrielle Aït Melloul', 'SMA', 'Industrielle', NULL,      40000),
    (N'Périmètre irrigué Chtouka',     'SMA', 'Agricole',     NULL,     500000)
) v(nom, code, type_zone, population, besoin)
JOIN ref.Region r ON r.code = v.code;

INSERT INTO distrib.Barrage_Zone (id_barrage, id_zone, part_pct)
SELECT b.id_barrage, z.id_zone, v.part
FROM (VALUES (N'Al Massira', N'Casablanca', 60), (N'Al Massira', N'Périmètre irrigué Doukkala', 100),
             (N'Bin El Ouidane', N'Béni Mellal', 100), (N'Bin El Ouidane', N'Périmètre irrigué Tadla', 100),
             (N'Youssef Ben Tachfine', N'Grand Agadir', 40), (N'Youssef Ben Tachfine', N'Zone industrielle Aït Melloul', 100)
) v(barrage, zone, part)
JOIN hydro.Barrage b ON b.nom = v.barrage
JOIN distrib.Zone_Consommation z ON z.nom = v.zone;

INSERT INTO distrib.Nappe_Zone (id_nappe, id_zone, part_pct)
SELECT n.id_nappe, z.id_zone, v.part
FROM (VALUES (N'Nappe de la Chaouia', N'Périmètre irrigué Doukkala', 10),
             (N'Nappe du Tadla', N'Périmètre irrigué Tadla', 25), (N'Nappe du Tadla', N'Béni Mellal', 20),
             (N'Nappe du Souss', N'Grand Agadir', 20), (N'Nappe du Souss', N'Périmètre irrigué Chtouka', 70)
) v(nappe, zone, part)
JOIN hydro.Nappe n ON n.nom = v.nappe
JOIN distrib.Zone_Consommation z ON z.nom = v.zone;

/* ---------- Secteurs de distribution (DMA) des zones urbaines ---------- */
INSERT INTO distrib.Secteur_Reseau (code, nom, id_zone, part_zone_pct, longueur_reseau_km, taux_pertes_base, mnf_ref_m3h, pression_ref_bar)
SELECT v.code, v.nom, z.id_zone, v.part, v.km, v.pertes,
       CAST(z.besoin_ref_m3_jour * v.part / 100.0 * 0.020 AS DECIMAL(8,2)), v.pression
FROM (VALUES
    ('CAS-ANFA', N'Casablanca — Anfa',          N'Casablanca',   30, 1150, 0.180, 3.2),
    ('CAS-AINS', N'Casablanca — Aïn Sebaâ',     N'Casablanca',   25,  980, 0.240, 2.9),
    ('CAS-HAYH', N'Casablanca — Hay Hassani',   N'Casablanca',   25, 1020, 0.210, 3.0),
    ('CAS-SIDM', N'Casablanca — Sidi Moumen',   N'Casablanca',   20,  860, 0.270, 2.7),
    ('BMK-CENT', N'Béni Mellal — Centre',       N'Béni Mellal',  55,  260, 0.220, 3.1),
    ('BMK-OULD', N'Béni Mellal — Ouled Hamdan', N'Béni Mellal',  45,  240, 0.250, 2.8),
    ('AGA-CENT', N'Agadir — Centre',            N'Grand Agadir', 40,  390, 0.170, 3.3),
    ('AGA-INEZ', N'Agadir — Inezgane',          N'Grand Agadir', 35,  340, 0.230, 2.9),
    ('AGA-DCHE', N'Agadir — Dcheira',           N'Grand Agadir', 25,  280, 0.260, 2.8)
) v(code, nom, zone, part, km, pertes, pression)
JOIN distrib.Zone_Consommation z ON z.nom = v.zone;

-- Envasement : capacité à la mise en service (valeurs INDICATIVES)
UPDATE hydro.Barrage SET capacite_initiale_mm3 = CASE nom WHEN N'Al Massira' THEN 2760 WHEN N'Bin El Ouidane' THEN 1500 ELSE 304 END;

-- Périmètres irrigués : surfaces INDICATIVES à l'échelle de la simulation, culture dominante, efficience
UPDATE distrib.Zone_Consommation
SET surface_irriguee_ha = CASE nom WHEN N'Périmètre irrigué Doukkala' THEN 20000 WHEN N'Périmètre irrigué Tadla' THEN 25000 ELSE 8000 END,
    culture_principale  = CASE nom WHEN N'Périmètre irrigué Doukkala' THEN 'CEREALES_BETTERAVE' WHEN N'Périmètre irrigué Tadla' THEN 'AGRUMES_OLIVIER' ELSE 'MARAICHAGE' END,
    efficience_irrigation = CASE nom WHEN N'Périmètre irrigué Doukkala' THEN 0.60 WHEN N'Périmètre irrigué Tadla' THEN 0.65 ELSE 0.90 END
WHERE type_zone = 'Agricole';

-- Coefficients culturaux mensuels simplifiés (ordres de grandeur FAO-56)
INSERT INTO ref.Coefficient_Cultural (culture, mois, kc)
SELECT c.culture, m.mois, CASE c.culture
        WHEN 'CEREALES_BETTERAVE' THEN CHOOSE(m.mois, 0.90, 1.10, 1.15, 1.00, 0.60, 0.30, 0.30, 0.30, 0.30, 0.40, 0.50, 0.70)
        WHEN 'AGRUMES_OLIVIER'    THEN CHOOSE(m.mois, 0.60, 0.60, 0.65, 0.65, 0.70, 0.70, 0.70, 0.70, 0.70, 0.65, 0.60, 0.60)
        ELSE                           CHOOSE(m.mois, 0.95, 1.00, 1.05, 1.00, 0.90, 0.80, 0.70, 0.70, 0.85, 0.95, 1.00, 0.95) END
FROM (VALUES ('CEREALES_BETTERAVE'), ('AGRUMES_OLIVIER'), ('MARAICHAGE')) c(culture)
CROSS JOIN (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12)) m(mois);

-- Équipes d'intervention (8 h par jour)
INSERT INTO pilotage.Equipe (nom, id_region, heures_jour)
SELECT v.nom, r.id_region, 8 FROM (VALUES (N'Équipe Casablanca 1', 'CAS'), (N'Équipe Casablanca 2', 'CAS'), (N'Équipe Casablanca 3', 'CAS'),
                                          (N'Équipe Béni Mellal 1', 'BMK'), (N'Équipe Béni Mellal 2', 'BMK'),
                                          (N'Équipe Agadir 1', 'SMA'), (N'Équipe Agadir 2', 'SMA')) v(nom, code)
JOIN ref.Region r ON r.code = v.code;

-- Nombre de branchements (Nc de la formule IWA) : environ 1 branchement pour 5 habitants
UPDATE s SET nb_branchements = CAST(z.population * s.part_zone_pct / 100.0 / 5 AS INT)
FROM distrib.Secteur_Reseau s JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone;

/* ---------- Courbes de gestion des barrages (taux minimal visé par mois, %) ---------- */
INSERT INTO hydro.Courbe_Gestion (id_barrage, mois, taux_cible_pct)
SELECT b.id_barrage, m.mois, v.taux
FROM hydro.Barrage b
CROSS APPLY (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12)) m(mois)
CROSS APPLY (SELECT CASE b.nom
        WHEN N'Al Massira'     THEN CHOOSE(m.mois, 32, 33, 35, 36, 36, 34, 32, 30, 28, 27, 28, 30)
        WHEN N'Bin El Ouidane' THEN CHOOSE(m.mois, 40, 42, 44, 46, 47, 46, 44, 41, 38, 36, 37, 39)
        ELSE                        CHOOSE(m.mois, 22, 23, 25, 26, 26, 25, 23, 21, 19, 18, 19, 21) END AS taux) v;

/* ---------- Liaisons de transfert HYPOTHÉTIQUES (scénario d'étude, inspiré de l'autoroute de l'eau) ---------- */
INSERT INTO hydro.Liaison_Transfert (id_barrage_source, id_barrage_cible, capacite_mm3_jour, energie_kwh_m3, libelle)
SELECT s.id_barrage, c.id_barrage, v.cap, v.energie, v.libelle
FROM (VALUES (N'Al Massira', N'Bin El Ouidane', 0.50, 1.20, N'Liaison hypothétique Oum Er-Rbia (étude)'),
             (N'Bin El Ouidane', N'Al Massira', 0.80, 0.30, N'Liaison hypothétique Oum Er-Rbia, sens gravitaire (étude)'),
             (N'Al Massira', N'Youssef Ben Tachfine', 0.30, 2.50, N'Autoroute de l''eau Sud hypothétique (étude)')) v(src, cib, cap, energie, libelle)
JOIN hydro.Barrage s ON s.nom = v.src
JOIN hydro.Barrage c ON c.nom = v.cib;

/* ---------- Eau de mer ---------- */
INSERT INTO mer.Station_Dessalement (nom, id_region, capacite_m3_jour, cout_m3_dh, energie_kwh_m3, part_renouvelable_pct)
SELECT v.nom, r.id_region, v.cap, v.cout, v.energie, v.enr
FROM (VALUES (N'Station de dessalement de Casablanca',  'CAS', 250000, 6.00, 3.50, 100),
             (N'Station de dessalement Chtouka-Agadir', 'SMA', 140000, 5.50, 3.60,  20)) v(nom, code, cap, cout, energie, enr)
JOIN ref.Region r ON r.code = v.code;

/* ---------- Graphe hydraulique (ouvrages + liaisons amont -> aval) ---------- */
INSERT INTO distrib.Ouvrage (code, nom, type_ouvrage, id_region, population_desservie)
SELECT v.code, v.nom, v.type_ouvrage, r.id_region, v.pop
FROM (VALUES
    ('B-MASSIRA', N'Barrage Al Massira',                  'BARRAGE',            'CAS', NULL),
    ('B-BINOUID', N'Barrage Bin El Ouidane',              'BARRAGE',            'BMK', NULL),
    ('B-YBT',     N'Barrage Youssef Ben Tachfine',        'BARRAGE',            'SMA', NULL),
    ('N-CHAOUIA', N'Nappe de la Chaouia',                 'NAPPE',              'CAS', NULL),
    ('N-TADLA',   N'Nappe du Tadla',                      'NAPPE',              'BMK', NULL),
    ('N-SOUSS',   N'Nappe du Souss',                      'NAPPE',              'SMA', NULL),
    ('D-CASA',    N'Dessalement de Casablanca',           'DESSALEMENT',        'CAS', NULL),
    ('D-CHTOUKA', N'Dessalement Chtouka-Agadir',          'DESSALEMENT',        'SMA', NULL),
    ('ST-CASA',   N'Station de traitement de Casablanca', 'STATION_TRAITEMENT', 'CAS', NULL),
    ('ST-BMK',    N'Station de traitement de Béni Mellal','STATION_TRAITEMENT', 'BMK', NULL),
    ('ST-AGA',    N'Station de traitement d''Agadir',     'STATION_TRAITEMENT', 'SMA', NULL),
    ('R-CASA-N',  N'Réservoir Casablanca Nord',           'RESERVOIR',          'CAS', NULL),
    ('R-CASA-S',  N'Réservoir Casablanca Sud',            'RESERVOIR',          'CAS', NULL),
    ('R-BMK',     N'Réservoir de Béni Mellal',            'RESERVOIR',          'BMK', NULL),
    ('R-AGA',     N'Réservoir d''Agadir',                 'RESERVOIR',          'SMA', NULL),
    ('P-DOUKKALA',N'Périmètre irrigué Doukkala',          'PERIMETRE_IRRIGUE',  'CAS', NULL),
    ('P-TADLA',   N'Périmètre irrigué Tadla',             'PERIMETRE_IRRIGUE',  'BMK', NULL),
    ('P-CHTOUKA', N'Périmètre irrigué Chtouka',           'PERIMETRE_IRRIGUE',  'SMA', NULL),
    ('I-AITMEL',  N'Zone industrielle Aït Melloul',       'ZONE_INDUSTRIELLE',  'SMA', NULL)
) v(code, nom, type_ouvrage, region, pop)
JOIN ref.Region r ON r.code = v.region;

-- un nœud par secteur, avec la population desservie
INSERT INTO distrib.Ouvrage (code, nom, type_ouvrage, id_region, population_desservie)
SELECT s.code, s.nom, 'SECTEUR', z.id_region, CAST(z.population * s.part_zone_pct / 100.0 AS INT)
FROM distrib.Secteur_Reseau s
JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone;

INSERT INTO distrib.Liaison_Hydraulique (id_amont, id_aval, capacite_m3_jour)
SELECT a.id_ouvrage, b.id_ouvrage, v.cap
FROM (VALUES
    ('B-MASSIRA','ST-CASA', 500000), ('B-MASSIRA','P-DOUKKALA', 1000000), ('N-CHAOUIA','P-DOUKKALA', 120000),
    ('D-CASA','R-CASA-N', 250000),   ('ST-CASA','R-CASA-N', 300000),      ('ST-CASA','R-CASA-S', 250000),
    ('R-CASA-N','CAS-ANFA', NULL),   ('R-CASA-S','CAS-ANFA', NULL),       ('R-CASA-N','CAS-AINS', NULL),
    ('R-CASA-N','CAS-SIDM', NULL),   ('R-CASA-S','CAS-HAYH', NULL),
    ('B-BINOUID','ST-BMK', 150000),  ('B-BINOUID','P-TADLA', 1300000),    ('N-TADLA','P-TADLA', 400000),
    ('N-TADLA','ST-BMK', 30000),     ('ST-BMK','R-BMK', 150000),          ('R-BMK','BMK-CENT', NULL), ('R-BMK','BMK-OULD', NULL),
    ('B-YBT','ST-AGA', 80000),       ('B-YBT','I-AITMEL', 50000),         ('N-SOUSS','ST-AGA', 40000),
    ('N-SOUSS','P-CHTOUKA', 400000), ('D-CHTOUKA','R-AGA', 140000),       ('D-CHTOUKA','P-CHTOUKA', 60000),
    ('ST-AGA','R-AGA', 120000),      ('R-AGA','AGA-CENT', NULL),          ('R-AGA','AGA-INEZ', NULL), ('R-AGA','AGA-DCHE', NULL)
) v(amont, aval, cap)
JOIN distrib.Ouvrage a ON a.code = v.amont
JOIN distrib.Ouvrage b ON b.code = v.aval;

/* ---------- Tarification progressive (prix indicatifs, DH HT / m³) ---------- */
INSERT INTO distrib.Tranche_Tarifaire (type_abonne, borne_inf_m3, borne_sup_m3, prix_m3_dh, libelle) VALUES
    ('Domestique',      0,    6,  2.80, N'Tranche sociale'),
    ('Domestique',      6,   12,  7.50, N'Tranche 2'),
    ('Domestique',     12,   20,  9.80, N'Tranche 3'),
    ('Domestique',     20, NULL, 14.00, N'Tranche 4 (dissuasive)'),
    ('Commercial',      0,   50, 10.20, N'Commercial'),
    ('Commercial',     50, NULL, 12.50, N'Commercial gros consommateur'),
    ('Administration',  0, NULL,  9.90, N'Administration');

/* ---------- Abonnés FICTIFS : 300 par secteur (génération ensembliste) ----------
   Les valeurs aléatoires (NEWID) sont d'abord figées dans une table temporaire :
   dans une CTE, NEWID() peut être réévalué à chaque référence et dupliquer des lignes. */
SELECT s.id_secteur, z.id_region,
       ROW_NUMBER() OVER (ORDER BY s.id_secteur, num.i) AS rang,
       ABS(CHECKSUM(NEWID())) AS h1, ABS(CHECKSUM(NEWID())) AS h2, ABS(CHECKSUM(NEWID())) AS h3
INTO #base_abonnes
FROM distrib.Secteur_Reseau s
JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
CROSS JOIN (SELECT TOP (300) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS i FROM sys.all_objects) num;

WITH prenoms AS (
    SELECT p, ROW_NUMBER() OVER (ORDER BY p) - 1 AS k FROM (VALUES
    ('Mohamed'),('Fatima'),('Youssef'),('Khadija'),('Ahmed'),('Aicha'),('Omar'),('Salma'),('Hamza'),('Imane'),
    ('Mehdi'),('Nadia'),('Rachid'),('Samira'),('Karim'),('Laila'),('Anas'),('Houda'),('Ayoub'),('Sanae')) t(p)),
noms AS (
    SELECT n, ROW_NUMBER() OVER (ORDER BY n) - 1 AS k FROM (VALUES
    ('Alaoui'),('Bennani'),('Tazi'),('El Idrissi'),('Berrada'),('Chraibi'),('El Amrani'),('Benjelloun'),('Lahlou'),('Fassi'),
    ('Ouazzani'),('Amrani'),('Saidi'),('Kettani'),('Zniber'),('Bouzid'),('Naciri'),('Haddad'),('Mansouri'),('Ait Ali')) t(n))
INSERT INTO distrib.Abonne (numero_contrat, nom_complet, cin, telephone, email, id_secteur, type_abonne, taille_foyer, date_abonnement)
SELECT CONCAT('C', RIGHT(CONCAT('000000000', b.rang), 9)),
       CONCAT(p.p, ' ', n.n),
       CONCAT(CASE b.id_region WHEN 1 THEN 'BK' WHEN 2 THEN 'I' ELSE 'J' END, RIGHT(CONCAT('000000', b.h1 % 1000000), 6)),
       CONCAT('06', RIGHT(CONCAT('00000000', b.h2 % 100000000), 8)),
       LOWER(CONCAT(p.p, '.', REPLACE(n.n, ' ', ''), b.rang, '@example.com')),
       b.id_secteur,
       CASE WHEN b.h3 % 100 < 90 THEN 'Domestique' WHEN b.h3 % 100 < 98 THEN 'Commercial' ELSE 'Administration' END,
       CASE WHEN b.h3 % 100 < 90 THEN 1 + b.h1 % 8 END,
       DATEADD(DAY, -(b.h2 % 7000), CAST('20240101' AS DATE))
FROM #base_abonnes b
JOIN prenoms p ON p.k = b.h1 % 20
JOIN noms n    ON n.k = b.h2 % 20;
DROP TABLE #base_abonnes;

/* ---------- Qualité : normes et points de contrôle ---------- */
INSERT INTO qualite.Norme (parametre, libelle, unite, valeur_min, valeur_max, gravite) VALUES
    ('PH',           N'pH',                        N'-',         6.5,  8.5,  'Attention'),
    ('TURBIDITE',    N'Turbidité',                 N'NTU',       NULL, 5.0,  'Attention'),
    ('CHLORE',       N'Chlore résiduel libre',     N'mg/L',      0.2,  1.0,  'Attention'),
    ('NITRATES',     N'Nitrates',                  N'mg/L',      NULL, 50.0, 'Critique'),
    ('CONDUCTIVITE', N'Conductivité',              N'µS/cm',     NULL, 2700, 'Attention'),
    ('COLIFORMES',   N'Coliformes (E. coli)',      N'UFC/100mL', NULL, 0,    'Critique');

INSERT INTO qualite.Point_Controle (code, nom, type_point, id_region, id_secteur)
SELECT v.code, v.nom, v.type_point, r.id_region, s.id_secteur
FROM (VALUES
    ('Q-CAS-ST', N'Sortie station de traitement Casablanca', 'SORTIE_TRAITEMENT', 'CAS', NULL),
    ('Q-CAS-DS', N'Sortie dessalement Casablanca',           'DESSALEMENT',       'CAS', NULL),
    ('Q-CAS-RN', N'Réservoir Casablanca Nord',               'RESERVOIR',         'CAS', NULL),
    ('Q-CAS-R1', N'Réseau Aïn Sebaâ',                        'RESEAU',            'CAS', 'CAS-AINS'),
    ('Q-CAS-R2', N'Réseau Sidi Moumen',                      'RESEAU',            'CAS', 'CAS-SIDM'),
    ('Q-BMK-ST', N'Sortie station de traitement Béni Mellal','SORTIE_TRAITEMENT', 'BMK', NULL),
    ('Q-BMK-RS', N'Réservoir de Béni Mellal',                'RESERVOIR',         'BMK', NULL),
    ('Q-BMK-R1', N'Réseau Béni Mellal Centre',               'RESEAU',            'BMK', 'BMK-CENT'),
    ('Q-BMK-R2', N'Réseau Ouled Hamdan',                     'RESEAU',            'BMK', 'BMK-OULD'),
    ('Q-AGA-ST', N'Sortie station de traitement Agadir',     'SORTIE_TRAITEMENT', 'SMA', NULL),
    ('Q-AGA-DS', N'Sortie dessalement Chtouka',              'DESSALEMENT',       'SMA', NULL),
    ('Q-AGA-RS', N'Réservoir d''Agadir',                     'RESERVOIR',         'SMA', NULL),
    ('Q-AGA-R1', N'Réseau Inezgane',                         'RESEAU',            'SMA', 'AGA-INEZ'),
    ('Q-AGA-R2', N'Réseau Dcheira',                          'RESEAU',            'SMA', 'AGA-DCHE')
) v(code, nom, type_point, region, secteur)
JOIN ref.Region r ON r.code = v.region
LEFT JOIN distrib.Secteur_Reseau s ON s.code = v.secteur;

/* ---------- Assainissement ---------- */
INSERT INTO assain.Station_Epuration (nom, id_zone, capacite_m3_jour, niveau_traitement, usage_reutilisation)
SELECT v.nom, z.id_zone, v.cap, v.niveau, v.usage
FROM (VALUES (N'STEP de Casablanca',    N'Casablanca',   420000, 'Secondaire', N'Espaces verts, nettoyage urbain'),
             (N'STEP de Béni Mellal',   N'Béni Mellal',   70000, 'Secondaire', N'Irrigation agricole'),
             (N'STEP du Grand Agadir',  N'Grand Agadir', 120000, 'Tertiaire',  N'Golfs, espaces verts')) v(nom, zone, cap, niveau, usage)
JOIN distrib.Zone_Consommation z ON z.nom = v.zone;

/* ---------- Registre des modèles d'IA ---------- */
INSERT INTO ia.Modele (code, tache, architecture, type_probleme) VALUES
    ('MLP_CONSO',   N'Prévision de la consommation J+1 par zone',          N'MLP 64-32-1 (ReLU, Dropout 0.1)',             'REGRESSION'),
    ('LSTM_APPORT', N'Prévision de l''apport d''eau J+1 par barrage',      N'LSTM(32) sur 14 jours + météo J+1, Dense 16', 'REGRESSION'),
    ('GRU_APPORT',  N'Prévision de l''apport d''eau J+1 (architecture concurrente)', N'GRU(32) sur 14 jours + météo J+1, Dense 16', 'REGRESSION'),
    ('CNN_APPORT',  N'Prévision de l''apport d''eau J+1 (convolution temporelle)', N'Conv1D 32x3 (x2) + pooling sur 14 jours + météo J+1, Dense 16', 'REGRESSION'),
    ('NBM_FUITES',  N'Détection de fuites par secteur (non supervisée)',   N'Modèle de comportement normal : MLP 18-32-16-3 (Huber), score = résidus dans le sens d''une fuite', 'ANOMALIE'),
    ('MLP_QUALITE', N'Risque de contamination bactérienne avant le résultat du laboratoire', N'MLP 32-16-1 (sigmoïde), pondération des classes', 'CLASSIFICATION'),
    ('TRANSFO_CONSO_7J', N'Prévision probabiliste de la consommation J+1 à J+7 par zone', N'Transformer encodeur (attention multi-têtes) sur 28 jours, quantiles 10/50/90 (perte pinball)', 'REGRESSION'),
    ('AE_COMPTEURS', N'Détection des compteurs anormaux (bloqué, fuite après compteur, fraude)', N'Autoencodeur dense 24-12-4-12-24 sur 24 mois de factures + k-means sur l''espace latent', 'ANOMALIE');
GO
PRINT N'02 — Données de référence chargées.';
GO

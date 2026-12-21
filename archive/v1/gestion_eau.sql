/* =====================================================================================
   PROJET  : Système intelligent de gestion des ressources en eau
   PARTIE 1: Base de données avancée — SQL Server / Transact-SQL

   Contenu : 1. Base + tables + contraintes + index
             2. Données de référence (régions, stations, montagnes, barrages, zones, dessalement)
             3. Fonctions (scalaires + table)
             4. Vues
             5. Triggers (alertes automatiques, protection de l'historique)
             6. Procédures stockées (transactions, TRY/CATCH, curseur, MERGE, OUTPUT, PIVOT)
             7. Simulation de 2 ans de données (1 année normale + 1 année sèche)
             8. Scénarios de test : PROBLÈME -> SOLUTION

   Version : SQL Server 2016 SP1 ou plus récent (CREATE OR ALTER, THROW, DATEFROMPARTS)
   Données : valeurs INDICATIVES / SIMULÉES. Remplacer par les données officielles
             (bulletins de remplissage des barrages, relevés météo, factures d'eau...).
   Unités  : barrages en Mm³ (millions de m³) ; consommation et dessalement en m³.
   Exécution : ouvrir dans SSMS (ou Azure Data Studio) et exécuter tout le script (F5).
   ===================================================================================== */

USE master;
GO
IF DB_ID(N'GestionEau') IS NOT NULL
BEGIN
    ALTER DATABASE GestionEau SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE GestionEau;
END;
GO
CREATE DATABASE GestionEau;
GO
USE GestionEau;
GO
SET NOCOUNT ON;
SET ANSI_NULLS ON;          -- options requises par l'index filtré (SSMS les active par défaut)
SET QUOTED_IDENTIFIER ON;
GO

/* =====================================================================================
   1. TABLES
   ===================================================================================== */

/* ---------- 1.1 Régions et normales de pluie (moyenne mensuelle "habituelle") ---------- */
CREATE TABLE dbo.Region (
    id_region   INT IDENTITY(1,1) CONSTRAINT PK_Region PRIMARY KEY,
    nom         NVARCHAR(100) NOT NULL CONSTRAINT UQ_Region_Nom UNIQUE
);

CREATE TABLE dbo.Normale_Pluie (
    id_region         INT NOT NULL CONSTRAINT FK_Normale_Region REFERENCES dbo.Region(id_region),
    mois              TINYINT NOT NULL CONSTRAINT CK_Normale_Mois CHECK (mois BETWEEN 1 AND 12),
    pluie_normale_mm  DECIMAL(6,2) NOT NULL CONSTRAINT CK_Normale_Pluie CHECK (pluie_normale_mm >= 0),
    CONSTRAINT PK_Normale_Pluie PRIMARY KEY (id_region, mois)
);

/* ---------- 1.2 LA PLUIE : stations météo et relevés quotidiens ---------- */
CREATE TABLE dbo.Station_Meteo (
    id_station  INT IDENTITY(1,1) CONSTRAINT PK_Station PRIMARY KEY,
    nom         NVARCHAR(100) NOT NULL CONSTRAINT UQ_Station_Nom UNIQUE,
    id_region   INT NOT NULL CONSTRAINT FK_Station_Region REFERENCES dbo.Region(id_region),
    altitude_m  INT NOT NULL CONSTRAINT DF_Station_Alt DEFAULT 0
);

CREATE TABLE dbo.Pluviometrie (
    id_mesure      BIGINT IDENTITY(1,1) CONSTRAINT PK_Pluviometrie PRIMARY KEY,
    id_station     INT NOT NULL CONSTRAINT FK_Pluie_Station REFERENCES dbo.Station_Meteo(id_station),
    date_mesure    DATE NOT NULL,
    pluie_mm       DECIMAL(6,2) NOT NULL CONSTRAINT CK_Pluie_Positive CHECK (pluie_mm >= 0),
    temperature_c  DECIMAL(4,1) NULL,
    CONSTRAINT UQ_Pluie_Station_Date UNIQUE (id_station, date_mesure)
);

/* ---------- 1.3 LA MONTAGNE : neige (réservoir naturel qui fond au printemps) ---------- */
CREATE TABLE dbo.Montagne (
    id_montagne         INT IDENTITY(1,1) CONSTRAINT PK_Montagne PRIMARY KEY,
    nom                 NVARCHAR(100) NOT NULL CONSTRAINT UQ_Montagne_Nom UNIQUE,
    id_region           INT NOT NULL CONSTRAINT FK_Montagne_Region REFERENCES dbo.Region(id_region),
    altitude_max_m      INT NOT NULL,
    surface_bassin_km2  DECIMAL(10,2) NOT NULL CONSTRAINT CK_Montagne_Surface CHECK (surface_bassin_km2 > 0)
);

CREATE TABLE dbo.Enneigement (
    id_mesure             BIGINT IDENTITY(1,1) CONSTRAINT PK_Enneigement PRIMARY KEY,
    id_montagne           INT NOT NULL CONSTRAINT FK_Neige_Montagne REFERENCES dbo.Montagne(id_montagne),
    date_mesure           DATE NOT NULL,
    epaisseur_cm          DECIMAL(6,2) NOT NULL CONSTRAINT CK_Neige_Epaisseur CHECK (epaisseur_cm >= 0),
    surface_enneigee_km2  DECIMAL(10,2) NOT NULL CONSTRAINT CK_Neige_Surface CHECK (surface_enneigee_km2 >= 0),
    temperature_c         DECIMAL(4,1) NULL,
    CONSTRAINT UQ_Neige_Montagne_Date UNIQUE (id_montagne, date_mesure)
);

/* ---------- 1.4 LES BARRAGES ---------- */
CREATE TABLE dbo.Barrage (
    id_barrage          INT IDENTITY(1,1) CONSTRAINT PK_Barrage PRIMARY KEY,
    nom                 NVARCHAR(100) NOT NULL CONSTRAINT UQ_Barrage_Nom UNIQUE,
    id_region           INT NOT NULL CONSTRAINT FK_Barrage_Region REFERENCES dbo.Region(id_region),
    id_montagne         INT NULL CONSTRAINT FK_Barrage_Montagne REFERENCES dbo.Montagne(id_montagne),
    capacite_mm3        DECIMAL(10,2) NOT NULL CONSTRAINT CK_Barrage_Capacite CHECK (capacite_mm3 > 0),
    volume_actuel_mm3   DECIMAL(12,4) NOT NULL,
    surface_bassin_km2  DECIMAL(10,2) NOT NULL,                 -- bassin versant
    coef_ruissellement  DECIMAL(4,3) NOT NULL CONSTRAINT DF_Barrage_Coef DEFAULT 0.030,
    seuil_alerte_pct    DECIMAL(5,2) NOT NULL CONSTRAINT DF_Barrage_SeuilA DEFAULT 40,
    seuil_critique_pct  DECIMAL(5,2) NOT NULL CONSTRAINT DF_Barrage_SeuilC DEFAULT 20,
    CONSTRAINT CK_Barrage_Volume CHECK (volume_actuel_mm3 BETWEEN 0 AND capacite_mm3),
    CONSTRAINT CK_Barrage_Seuils CHECK (seuil_critique_pct < seuil_alerte_pct)
);

CREATE TABLE dbo.Mesure_Barrage (
    id_mesure        BIGINT IDENTITY(1,1) CONSTRAINT PK_Mesure_Barrage PRIMARY KEY,
    id_barrage       INT NOT NULL CONSTRAINT FK_Mesure_Barrage REFERENCES dbo.Barrage(id_barrage),
    date_mesure      DATE NOT NULL,
    volume_mm3       DECIMAL(12,4) NOT NULL,
    apport_mm3       DECIMAL(12,4) NOT NULL CONSTRAINT DF_MB_Apport DEFAULT 0,  -- eau qui entre (pluie + neige)
    lacher_mm3       DECIMAL(12,4) NOT NULL CONSTRAINT DF_MB_Lacher DEFAULT 0,  -- eau envoyée aux zones
    evaporation_mm3  DECIMAL(12,4) NOT NULL CONSTRAINT DF_MB_Evap   DEFAULT 0,
    deversement_mm3  DECIMAL(12,4) NOT NULL CONSTRAINT DF_MB_Dev    DEFAULT 0,  -- trop-plein (crue)
    CONSTRAINT UQ_Mesure_Barrage_Date UNIQUE (id_barrage, date_mesure)
);

/* ---------- 1.5 LA CONSOMMATION QUOTIDIENNE ---------- */
CREATE TABLE dbo.Zone_Consommation (
    id_zone             INT IDENTITY(1,1) CONSTRAINT PK_Zone PRIMARY KEY,
    nom                 NVARCHAR(100) NOT NULL CONSTRAINT UQ_Zone_Nom UNIQUE,
    id_region           INT NOT NULL CONSTRAINT FK_Zone_Region REFERENCES dbo.Region(id_region),
    type_zone           VARCHAR(20) NOT NULL CONSTRAINT CK_Zone_Type CHECK (type_zone IN ('Urbaine','Agricole','Industrielle')),
    population          INT NULL,
    besoin_ref_m3_jour  DECIMAL(12,2) NOT NULL CONSTRAINT CK_Zone_Besoin CHECK (besoin_ref_m3_jour > 0),
    coef_restriction    DECIMAL(3,2) NOT NULL CONSTRAINT DF_Zone_Coef DEFAULT 1.00,   -- 1 = pas de rationnement
    CONSTRAINT CK_Zone_Coef CHECK (coef_restriction BETWEEN 0 AND 1)
);

-- Quel barrage alimente quelle zone, et pour quelle part de ses besoins
CREATE TABLE dbo.Barrage_Zone (
    id_barrage  INT NOT NULL CONSTRAINT FK_BZ_Barrage REFERENCES dbo.Barrage(id_barrage),
    id_zone     INT NOT NULL CONSTRAINT FK_BZ_Zone REFERENCES dbo.Zone_Consommation(id_zone),
    part_pct    DECIMAL(5,2) NOT NULL CONSTRAINT CK_BZ_Part CHECK (part_pct > 0 AND part_pct <= 100),
    CONSTRAINT PK_Barrage_Zone PRIMARY KEY (id_barrage, id_zone)
);

CREATE TABLE dbo.Consommation_Quotidienne (
    id_conso    BIGINT IDENTITY(1,1) CONSTRAINT PK_Conso PRIMARY KEY,
    id_zone     INT NOT NULL CONSTRAINT FK_Conso_Zone REFERENCES dbo.Zone_Consommation(id_zone),
    date_conso  DATE NOT NULL,
    volume_m3   DECIMAL(14,2) NOT NULL CONSTRAINT CK_Conso_Volume CHECK (volume_m3 >= 0),
    CONSTRAINT UQ_Conso_Zone_Date UNIQUE (id_zone, date_conso)
);

/* ---------- 1.6 L'EAU DE MER : stations de dessalement ---------- */
CREATE TABLE dbo.Station_Dessalement (
    id_station_dess   INT IDENTITY(1,1) CONSTRAINT PK_Station_Dess PRIMARY KEY,
    nom               NVARCHAR(100) NOT NULL CONSTRAINT UQ_StationDess_Nom UNIQUE,
    id_region         INT NOT NULL CONSTRAINT FK_StationDess_Region REFERENCES dbo.Region(id_region),
    capacite_m3_jour  DECIMAL(12,2) NOT NULL CONSTRAINT CK_StationDess_Cap CHECK (capacite_m3_jour > 0),
    cout_m3_dh        DECIMAL(6,2) NOT NULL,
    energie_kwh_m3    DECIMAL(5,2) NOT NULL
);

CREATE TABLE dbo.Production_Dessalement (
    id_prod          BIGINT IDENTITY(1,1) CONSTRAINT PK_Prod_Dess PRIMARY KEY,
    id_station_dess  INT NOT NULL CONSTRAINT FK_Prod_Station REFERENCES dbo.Station_Dessalement(id_station_dess),
    date_prod        DATE NOT NULL,
    volume_m3        DECIMAL(12,2) NOT NULL CONSTRAINT CK_Prod_Volume CHECK (volume_m3 >= 0),
    statut           VARCHAR(12) NOT NULL CONSTRAINT DF_Prod_Statut DEFAULT 'Realisee'
                     CONSTRAINT CK_Prod_Statut CHECK (statut IN ('Realisee','Planifiee')),
    CONSTRAINT UQ_Prod_Station_Date UNIQUE (id_station_dess, date_prod, statut)
);

/* ---------- 1.7 LA GESTION : allocations, alertes, prévisions IA, journal ---------- */
CREATE TABLE dbo.Allocation_Eau (
    id_allocation    BIGINT IDENTITY(1,1) CONSTRAINT PK_Allocation PRIMARY KEY,
    id_barrage       INT NOT NULL CONSTRAINT FK_Alloc_Barrage REFERENCES dbo.Barrage(id_barrage),
    id_zone          INT NOT NULL CONSTRAINT FK_Alloc_Zone REFERENCES dbo.Zone_Consommation(id_zone),
    date_allocation  DATE NOT NULL,
    volume_m3        DECIMAL(14,2) NOT NULL CONSTRAINT CK_Alloc_Volume CHECK (volume_m3 > 0),
    date_saisie      DATETIME2(0) NOT NULL CONSTRAINT DF_Alloc_Saisie DEFAULT SYSDATETIME()
);

CREATE TABLE dbo.Alerte (
    id_alerte       BIGINT IDENTITY(1,1) CONSTRAINT PK_Alerte PRIMARY KEY,
    date_alerte     DATETIME2(0) NOT NULL CONSTRAINT DF_Alerte_Date DEFAULT SYSDATETIME(),
    date_concernee  DATE NOT NULL,
    categorie       VARCHAR(30) NOT NULL CONSTRAINT CK_Alerte_Categorie CHECK (categorie IN
                    ('SECHERESSE','NIVEAU_BAS','NIVEAU_CRITIQUE','AUTONOMIE_FAIBLE',
                     'CRUE','DEVERSEMENT','SURCONSOMMATION','RATIONNEMENT')),
    niveau          VARCHAR(10) NOT NULL CONSTRAINT CK_Alerte_Niveau CHECK (niveau IN ('Info','Attention','Critique')),
    id_region       INT NULL CONSTRAINT FK_Alerte_Region  REFERENCES dbo.Region(id_region),
    id_barrage      INT NULL CONSTRAINT FK_Alerte_Barrage REFERENCES dbo.Barrage(id_barrage),
    id_zone         INT NULL CONSTRAINT FK_Alerte_Zone    REFERENCES dbo.Zone_Consommation(id_zone),
    message         NVARCHAR(400) NOT NULL,
    traitee         BIT NOT NULL CONSTRAINT DF_Alerte_Traitee DEFAULT 0
);

-- Prévisions calculées par les réseaux de neurones (Python) et réécrites dans la base
CREATE TABLE dbo.Prevision_IA (
    id_prevision     BIGINT IDENTITY(1,1) CONSTRAINT PK_Prevision PRIMARY KEY,
    type_prevision   VARCHAR(20) NOT NULL CONSTRAINT CK_Prev_Type CHECK (type_prevision IN ('CONSOMMATION','APPORT_BARRAGE')),
    id_objet         INT NOT NULL,              -- id_zone (CONSOMMATION) ou id_barrage (APPORT_BARRAGE)
    date_cible       DATE NOT NULL,
    valeur           DECIMAL(16,4) NOT NULL,    -- m³ (consommation) ou Mm³ (apport)
    modele           VARCHAR(50) NOT NULL,
    date_generation  DATETIME2(0) NOT NULL CONSTRAINT DF_Prev_Date DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_Prevision UNIQUE (type_prevision, id_objet, date_cible, modele)
);

CREATE TABLE dbo.Journal_Operation (
    id_journal   BIGINT IDENTITY(1,1) CONSTRAINT PK_Journal PRIMARY KEY,
    date_op      DATETIME2(0) NOT NULL CONSTRAINT DF_Journal_Date DEFAULT SYSDATETIME(),
    utilisateur  NVARCHAR(128) NOT NULL CONSTRAINT DF_Journal_User DEFAULT SUSER_SNAME(),
    operation    VARCHAR(50) NOT NULL,
    details      NVARCHAR(500) NULL
);

/* ---------- 1.8 Index (performances des requêtes par date) ---------- */
CREATE INDEX IX_Pluie_Date       ON dbo.Pluviometrie (date_mesure) INCLUDE (id_station, pluie_mm, temperature_c);
CREATE INDEX IX_Conso_Date       ON dbo.Consommation_Quotidienne (date_conso) INCLUDE (id_zone, volume_m3);
CREATE INDEX IX_MesureB_Date     ON dbo.Mesure_Barrage (id_barrage, date_mesure DESC) INCLUDE (lacher_mm3, evaporation_mm3, apport_mm3);
CREATE INDEX IX_Alerte_NonTraitee ON dbo.Alerte (categorie, date_concernee) WHERE traitee = 0;   -- index filtré
GO

/* =====================================================================================
   2. DONNÉES DE RÉFÉRENCE (valeurs indicatives)
   ===================================================================================== */
INSERT INTO dbo.Region (nom) VALUES (N'Casablanca-Settat'), (N'Béni Mellal-Khénifra'), (N'Souss-Massa');

INSERT INTO dbo.Normale_Pluie (id_region, mois, pluie_normale_mm)
SELECT r.id_region, v.mois, v.mm
FROM (VALUES
    (N'Casablanca-Settat', 1, 65), (N'Casablanca-Settat', 2, 55), (N'Casablanca-Settat', 3, 50),
    (N'Casablanca-Settat', 4, 40), (N'Casablanca-Settat', 5, 20), (N'Casablanca-Settat', 6, 5),
    (N'Casablanca-Settat', 7, 1),  (N'Casablanca-Settat', 8, 1),  (N'Casablanca-Settat', 9, 8),
    (N'Casablanca-Settat',10, 40), (N'Casablanca-Settat',11, 75), (N'Casablanca-Settat',12, 80),
    (N'Béni Mellal-Khénifra', 1, 80), (N'Béni Mellal-Khénifra', 2, 75), (N'Béni Mellal-Khénifra', 3, 70),
    (N'Béni Mellal-Khénifra', 4, 60), (N'Béni Mellal-Khénifra', 5, 35), (N'Béni Mellal-Khénifra', 6, 12),
    (N'Béni Mellal-Khénifra', 7, 5),  (N'Béni Mellal-Khénifra', 8, 6),  (N'Béni Mellal-Khénifra', 9, 18),
    (N'Béni Mellal-Khénifra',10, 50), (N'Béni Mellal-Khénifra',11, 80), (N'Béni Mellal-Khénifra',12, 85),
    (N'Souss-Massa', 1, 45), (N'Souss-Massa', 2, 35), (N'Souss-Massa', 3, 30),
    (N'Souss-Massa', 4, 15), (N'Souss-Massa', 5, 5),  (N'Souss-Massa', 6, 1),
    (N'Souss-Massa', 7, 0),  (N'Souss-Massa', 8, 1),  (N'Souss-Massa', 9, 5),
    (N'Souss-Massa',10, 20), (N'Souss-Massa',11, 40), (N'Souss-Massa',12, 50)
) v(region, mois, mm)
JOIN dbo.Region r ON r.nom = v.region;

INSERT INTO dbo.Station_Meteo (nom, id_region, altitude_m)
SELECT v.nom, r.id_region, v.alt
FROM (VALUES
    (N'Casablanca-Anfa', N'Casablanca-Settat', 60),
    (N'Settat',          N'Casablanca-Settat', 370),
    (N'Béni Mellal',     N'Béni Mellal-Khénifra', 470),
    (N'Azilal',          N'Béni Mellal-Khénifra', 1350),
    (N'Khénifra',        N'Béni Mellal-Khénifra', 830),
    (N'Agadir',          N'Souss-Massa', 20),
    (N'Taroudant',       N'Souss-Massa', 250)
) v(nom, region, alt)
JOIN dbo.Region r ON r.nom = v.region;

INSERT INTO dbo.Montagne (nom, id_region, altitude_max_m, surface_bassin_km2)
SELECT v.nom, r.id_region, v.alt, v.surface
FROM (VALUES
    (N'Haut Atlas central', N'Béni Mellal-Khénifra', 4071, 1500),
    (N'Moyen Atlas',        N'Béni Mellal-Khénifra', 3340, 2000),
    (N'Anti-Atlas',         N'Souss-Massa',          2531, 1500)
) v(nom, region, alt, surface)
JOIN dbo.Region r ON r.nom = v.region;

INSERT INTO dbo.Barrage (nom, id_region, id_montagne, capacite_mm3, volume_actuel_mm3,
                         surface_bassin_km2, coef_ruissellement, seuil_alerte_pct, seuil_critique_pct)
SELECT v.nom, r.id_region, m.id_montagne, v.capacite, v.volume, v.bassin, v.coef, 40, 20
FROM (VALUES
    (N'Al Massira',           N'Casablanca-Settat',    N'Moyen Atlas',        2657, 900, 28500, 0.020),
    (N'Bin El Ouidane',       N'Béni Mellal-Khénifra', N'Haut Atlas central', 1215, 500,  6400, 0.030),
    (N'Youssef Ben Tachfine', N'Souss-Massa',          N'Anti-Atlas',          298,  62,  3800, 0.025)
) v(nom, region, montagne, capacite, volume, bassin, coef)
JOIN dbo.Region r   ON r.nom = v.region
JOIN dbo.Montagne m ON m.nom = v.montagne;

INSERT INTO dbo.Zone_Consommation (nom, id_region, type_zone, population, besoin_ref_m3_jour)
SELECT v.nom, r.id_region, v.type_zone, v.population, v.besoin
FROM (VALUES
    (N'Casablanca',                  N'Casablanca-Settat',    'Urbaine',      4300000,  645000),
    (N'Périmètre irrigué Doukkala',  N'Casablanca-Settat',    'Agricole',     NULL,     900000),
    (N'Béni Mellal',                 N'Béni Mellal-Khénifra', 'Urbaine',      600000,    90000),
    (N'Périmètre irrigué Tadla',     N'Béni Mellal-Khénifra', 'Agricole',     NULL,    1200000),
    (N'Grand Agadir',                N'Souss-Massa',          'Urbaine',      1000000,  150000),
    (N'Zone industrielle Aït Melloul', N'Souss-Massa',        'Industrielle', NULL,      40000)
) v(nom, region, type_zone, population, besoin)
JOIN dbo.Region r ON r.nom = v.region;

INSERT INTO dbo.Barrage_Zone (id_barrage, id_zone, part_pct)
SELECT b.id_barrage, z.id_zone, v.part
FROM (VALUES
    (N'Al Massira',           N'Casablanca',                     60),   -- le reste vient du dessalement
    (N'Al Massira',           N'Périmètre irrigué Doukkala',    100),
    (N'Bin El Ouidane',       N'Béni Mellal',                   100),
    (N'Bin El Ouidane',       N'Périmètre irrigué Tadla',       100),
    (N'Youssef Ben Tachfine', N'Grand Agadir',                   40),   -- le reste : dessalement + nappe
    (N'Youssef Ben Tachfine', N'Zone industrielle Aït Melloul', 100)
) v(barrage, zone, part)
JOIN dbo.Barrage b           ON b.nom = v.barrage
JOIN dbo.Zone_Consommation z ON z.nom = v.zone;

INSERT INTO dbo.Station_Dessalement (nom, id_region, capacite_m3_jour, cout_m3_dh, energie_kwh_m3)
SELECT v.nom, r.id_region, v.cap, v.cout, v.energie
FROM (VALUES
    (N'Station de dessalement de Casablanca', N'Casablanca-Settat', 250000, 6.00, 3.50),
    (N'Station de dessalement Chtouka-Agadir', N'Souss-Massa',      140000, 5.50, 3.60)
) v(nom, region, cap, cout, energie)
JOIN dbo.Region r ON r.nom = v.region;
GO

/* =====================================================================================
   3. FONCTIONS
   ===================================================================================== */

-- 3.1 Taux de remplissage actuel d'un barrage (%)
CREATE OR ALTER FUNCTION dbo.fn_TauxRemplissage (@id_barrage INT)
RETURNS DECIMAL(5,2)
AS
BEGIN
    DECLARE @taux DECIMAL(5,2);
    SELECT @taux = CAST(volume_actuel_mm3 * 100.0 / capacite_mm3 AS DECIMAL(5,2))
    FROM dbo.Barrage
    WHERE id_barrage = @id_barrage;
    RETURN @taux;
END;
GO

-- 3.2 État d'un barrage : CRITIQUE / ALERTE / NORMAL / PLEIN
CREATE OR ALTER FUNCTION dbo.fn_EtatBarrage (@id_barrage INT)
RETURNS VARCHAR(10)
AS
BEGIN
    DECLARE @taux DECIMAL(7,2), @alerte DECIMAL(5,2), @critique DECIMAL(5,2);
    SELECT @taux     = volume_actuel_mm3 * 100.0 / capacite_mm3,
           @alerte   = seuil_alerte_pct,
           @critique = seuil_critique_pct
    FROM dbo.Barrage
    WHERE id_barrage = @id_barrage;

    RETURN CASE
               WHEN @taux IS NULL     THEN NULL
               WHEN @taux < @critique THEN 'CRITIQUE'
               WHEN @taux < @alerte   THEN 'ALERTE'
               WHEN @taux >= 95       THEN 'PLEIN'
               ELSE 'NORMAL'
           END;
END;
GO

-- 3.3 Pluie cumulée d'une région entre deux dates (moyenne des stations, en mm)
CREATE OR ALTER FUNCTION dbo.fn_PluieCumulee (@id_region INT, @debut DATE, @fin DATE)
RETURNS DECIMAL(8,2)
AS
BEGIN
    DECLARE @total DECIMAL(8,2);
    SELECT @total = AVG(t.total_station)
    FROM (
        SELECT SUM(p.pluie_mm) AS total_station
        FROM dbo.Pluviometrie p
        JOIN dbo.Station_Meteo s ON s.id_station = p.id_station
        WHERE s.id_region = @id_region
          AND p.date_mesure BETWEEN @debut AND @fin
        GROUP BY p.id_station
    ) t;
    RETURN ISNULL(@total, 0);
END;
GO

-- 3.4 Indice de sécheresse : pluie des 30 derniers jours en % de la normale du mois
--     >= 80 % : normal | 50-80 % : sécheresse modérée | < 50 % : sécheresse sévère
CREATE OR ALTER FUNCTION dbo.fn_IndiceSecheresse (@id_region INT, @date DATE)
RETURNS DECIMAL(6,2)
AS
BEGIN
    DECLARE @pluie DECIMAL(8,2), @normale DECIMAL(6,2);

    SELECT @normale = pluie_normale_mm
    FROM dbo.Normale_Pluie
    WHERE id_region = @id_region AND mois = MONTH(@date);

    IF @normale IS NULL OR @normale < 10
        RETURN NULL;                               -- saison sèche : indice non significatif

    SET @pluie = dbo.fn_PluieCumulee(@id_region, DATEADD(DAY, -29, @date), @date);
    RETURN CAST(@pluie * 100.0 / @normale AS DECIMAL(6,2));
END;
GO

-- 3.5 Apport d'eau dû à la fonte des neiges un jour donné (Mm³)
--     fonte (m) x surface enneigée (km²) x 0,2 (équivalent en eau) x 0,3 (part qui arrive au barrage)
CREATE OR ALTER FUNCTION dbo.fn_ApportFonteNeige (@id_montagne INT, @date DATE)
RETURNS DECIMAL(12,4)
AS
BEGIN
    DECLARE @e_hier DECIMAL(6,2), @e_auj DECIMAL(6,2), @surface DECIMAL(10,2);

    SELECT @e_auj = epaisseur_cm
    FROM dbo.Enneigement
    WHERE id_montagne = @id_montagne AND date_mesure = @date;

    SELECT @e_hier = epaisseur_cm, @surface = surface_enneigee_km2
    FROM dbo.Enneigement
    WHERE id_montagne = @id_montagne AND date_mesure = DATEADD(DAY, -1, @date);

    IF @e_auj IS NULL OR @e_hier IS NULL OR @e_auj >= @e_hier
        RETURN 0;

    RETURN CAST((@e_hier - @e_auj) / 100.0 * @surface * 0.2 * 0.3 AS DECIMAL(12,4));
END;
GO

-- 3.6 Consommation moyenne d'une zone sur les N derniers jours (m³/jour)
CREATE OR ALTER FUNCTION dbo.fn_ConsommationMoyenne (@id_zone INT, @date_ref DATE, @nb_jours INT)
RETURNS DECIMAL(14,2)
AS
BEGIN
    DECLARE @moyenne DECIMAL(14,2);
    SELECT @moyenne = AVG(volume_m3)
    FROM dbo.Consommation_Quotidienne
    WHERE id_zone = @id_zone
      AND date_conso >  DATEADD(DAY, -@nb_jours, @date_ref)
      AND date_conso <= @date_ref;
    RETURN ISNULL(@moyenne, 0);
END;
GO

-- 3.7 Jours d'autonomie d'un barrage s'il ne pleut plus
--     (volume au-dessus de la tranche morte de 5 %) / (lâchers + évaporation moyens des 30 derniers jours)
CREATE OR ALTER FUNCTION dbo.fn_JoursAutonomie (@id_barrage INT)
RETURNS INT
AS
BEGIN
    DECLARE @volume_utile DECIMAL(12,4), @perte_jour DECIMAL(12,4);

    SELECT @volume_utile = volume_actuel_mm3 - capacite_mm3 * 0.05
    FROM dbo.Barrage
    WHERE id_barrage = @id_barrage;

    SELECT @perte_jour = AVG(t.lacher_mm3 + t.evaporation_mm3)
    FROM (SELECT TOP (30) lacher_mm3, evaporation_mm3
          FROM dbo.Mesure_Barrage
          WHERE id_barrage = @id_barrage
          ORDER BY date_mesure DESC) t;

    IF @volume_utile IS NULL RETURN NULL;
    IF @volume_utile <= 0 RETURN 0;
    IF @perte_jour IS NULL OR @perte_jour <= 0 RETURN NULL;
    RETURN CAST(FLOOR(@volume_utile / @perte_jour) AS INT);
END;
GO

-- 3.8 Fonction TABLE : bilan hydrique d'une journée par région
CREATE OR ALTER FUNCTION dbo.fn_BilanQuotidien (@date DATE)
RETURNS TABLE
AS
RETURN
(
    SELECT r.id_region,
           r.nom                                   AS region,
           ISNULL(c.conso_m3, 0)                   AS consommation_m3,
           ISNULL(l.lacher_m3, 0)                  AS fourni_barrages_m3,
           ISNULL(d.dessal_m3, 0)                  AS fourni_dessalement_m3,
           ISNULL(c.conso_m3, 0) - ISNULL(l.lacher_m3, 0) - ISNULL(d.dessal_m3, 0)
                                                   AS solde_m3,   -- > 0 : couvert par les nappes (ou déficit) ; < 0 : excédent
           CAST(ISNULL(d.dessal_m3, 0) * 100.0 / NULLIF(c.conso_m3, 0) AS DECIMAL(5,1))
                                                   AS part_eau_de_mer_pct
    FROM dbo.Region r
    OUTER APPLY (SELECT SUM(cq.volume_m3) AS conso_m3
                 FROM dbo.Consommation_Quotidienne cq
                 JOIN dbo.Zone_Consommation z ON z.id_zone = cq.id_zone
                 WHERE z.id_region = r.id_region AND cq.date_conso = @date) c
    OUTER APPLY (SELECT SUM(mb.lacher_mm3) * 1000000 AS lacher_m3
                 FROM dbo.Mesure_Barrage mb
                 JOIN dbo.Barrage b ON b.id_barrage = mb.id_barrage
                 WHERE b.id_region = r.id_region AND mb.date_mesure = @date) l
    OUTER APPLY (SELECT SUM(pd.volume_m3) AS dessal_m3
                 FROM dbo.Production_Dessalement pd
                 JOIN dbo.Station_Dessalement sd ON sd.id_station_dess = pd.id_station_dess
                 WHERE sd.id_region = r.id_region AND pd.date_prod = @date AND pd.statut = 'Realisee') d
);
GO

/* =====================================================================================
   4. VUES (tableau de bord)
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.vw_EtatBarrages
AS
SELECT b.id_barrage,
       b.nom                                AS barrage,
       r.nom                                AS region,
       b.capacite_mm3,
       CAST(b.volume_actuel_mm3 AS DECIMAL(10,2)) AS volume_actuel_mm3,
       dbo.fn_TauxRemplissage(b.id_barrage) AS taux_pct,
       dbo.fn_EtatBarrage(b.id_barrage)     AS etat,
       dbo.fn_JoursAutonomie(b.id_barrage)  AS jours_autonomie_sans_pluie,
       (SELECT MAX(mb.date_mesure) FROM dbo.Mesure_Barrage mb WHERE mb.id_barrage = b.id_barrage) AS derniere_mesure
FROM dbo.Barrage b
JOIN dbo.Region r ON r.id_region = b.id_region;
GO

CREATE OR ALTER VIEW dbo.vw_ConsommationJournaliere
AS
SELECT z.id_zone,
       z.nom          AS zone,
       z.type_zone,
       r.nom          AS region,
       c.date_conso,
       c.volume_m3,
       CAST(z.besoin_ref_m3_jour * z.coef_restriction AS DECIMAL(14,2)) AS quota_m3,
       CAST((c.volume_m3 - z.besoin_ref_m3_jour * z.coef_restriction) * 100.0
            / NULLIF(z.besoin_ref_m3_jour * z.coef_restriction, 0) AS DECIMAL(7,1)) AS ecart_quota_pct,
       CAST(c.volume_m3 * 1000.0 / NULLIF(z.population, 0) AS DECIMAL(8,1))       AS litres_par_habitant
FROM dbo.Consommation_Quotidienne c
JOIN dbo.Zone_Consommation z ON z.id_zone = c.id_zone
JOIN dbo.Region r            ON r.id_region = z.id_region;
GO

CREATE OR ALTER VIEW dbo.vw_AlertesActives
AS
SELECT a.id_alerte, a.date_concernee, a.categorie, a.niveau,
       r.nom AS region, b.nom AS barrage, z.nom AS zone, a.message
FROM dbo.Alerte a
LEFT JOIN dbo.Region r            ON r.id_region  = a.id_region
LEFT JOIN dbo.Barrage b           ON b.id_barrage = a.id_barrage
LEFT JOIN dbo.Zone_Consommation z ON z.id_zone    = a.id_zone
WHERE a.traitee = 0;
GO

/* =====================================================================================
   5. TRIGGERS (surveillance automatique)
   ===================================================================================== */

-- 5.1 Barrage : niveau bas / critique + déversement (crue)
CREATE OR ALTER TRIGGER dbo.trg_MesureBarrage_Alerte
ON dbo.Mesure_Barrage
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO dbo.Alerte (date_concernee, categorie, niveau, id_region, id_barrage, message)
    SELECT i.date_mesure, x.categorie,
           CASE x.categorie WHEN 'NIVEAU_CRITIQUE' THEN 'Critique' ELSE 'Attention' END,
           b.id_region, b.id_barrage,
           CONCAT(N'Barrage ', b.nom, N' : taux de remplissage ', t.taux, N' % (seuil ',
                  CASE x.categorie WHEN 'NIVEAU_CRITIQUE' THEN b.seuil_critique_pct ELSE b.seuil_alerte_pct END, N' %)')
    FROM inserted i
    JOIN dbo.Barrage b ON b.id_barrage = i.id_barrage
    CROSS APPLY (SELECT CAST(i.volume_mm3 * 100.0 / b.capacite_mm3 AS DECIMAL(5,2)) AS taux) t
    CROSS APPLY (SELECT CASE WHEN t.taux < b.seuil_critique_pct THEN 'NIVEAU_CRITIQUE' ELSE 'NIVEAU_BAS' END AS categorie) x
    WHERE t.taux < b.seuil_alerte_pct
      AND NOT EXISTS (SELECT 1 FROM dbo.Alerte a          -- pas de doublon tant que l'alerte n'est pas traitée
                      WHERE a.id_barrage = b.id_barrage AND a.categorie = x.categorie AND a.traitee = 0);

    INSERT INTO dbo.Alerte (date_concernee, categorie, niveau, id_region, id_barrage, message)
    SELECT i.date_mesure, 'DEVERSEMENT', 'Critique', b.id_region, b.id_barrage,
           CONCAT(N'Barrage ', b.nom, N' plein : ', i.deversement_mm3,
                  N' Mm³ évacués. Prévenir les communes en aval (risque d''inondation).')
    FROM inserted i
    JOIN dbo.Barrage b ON b.id_barrage = i.id_barrage
    WHERE i.deversement_mm3 > 0
      AND NOT EXISTS (SELECT 1 FROM dbo.Alerte a
                      WHERE a.id_barrage = b.id_barrage AND a.categorie = 'DEVERSEMENT' AND a.traitee = 0);
END;
GO

-- 5.2 Pluie : fortes pluies => risque de crue / inondation
CREATE OR ALTER TRIGGER dbo.trg_Pluviometrie_Crue
ON dbo.Pluviometrie
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.Alerte (date_concernee, categorie, niveau, id_region, message)
    SELECT i.date_mesure, 'CRUE',
           CASE WHEN MAX(i.pluie_mm) >= 80 THEN 'Critique' ELSE 'Attention' END,
           s.id_region,
           CONCAT(N'Fortes pluies (', r.nom, N') : jusqu''à ', MAX(i.pluie_mm),
                  N' mm en 24 h. Surveiller les oueds et préparer les lâchers préventifs.')
    FROM inserted i
    JOIN dbo.Station_Meteo s ON s.id_station = i.id_station
    JOIN dbo.Region r        ON r.id_region  = s.id_region
    WHERE i.pluie_mm >= 50
      AND NOT EXISTS (SELECT 1 FROM dbo.Alerte a
                      WHERE a.categorie = 'CRUE' AND a.id_region = s.id_region AND a.date_concernee = i.date_mesure)
    GROUP BY i.date_mesure, s.id_region, r.nom;
END;
GO

-- 5.3 Consommation : dépassement du quota (fuite, gaspillage, non-respect du rationnement)
CREATE OR ALTER TRIGGER dbo.trg_Consommation_Surconsommation
ON dbo.Consommation_Quotidienne
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.Alerte (date_concernee, categorie, niveau, id_region, id_zone, message)
    SELECT i.date_conso, 'SURCONSOMMATION',
           CASE WHEN i.volume_m3 > z.besoin_ref_m3_jour * z.coef_restriction * 1.5 THEN 'Critique' ELSE 'Attention' END,
           z.id_region, z.id_zone,
           CONCAT(N'Zone ', z.nom, N' : ', FORMAT(i.volume_m3, 'N0'), N' m³ consommés pour un quota de ',
                  FORMAT(z.besoin_ref_m3_jour * z.coef_restriction, 'N0'), N' m³. Vérifier fuites / gaspillage.')
    FROM inserted i
    JOIN dbo.Zone_Consommation z ON z.id_zone = i.id_zone
    WHERE i.volume_m3 > z.besoin_ref_m3_jour * z.coef_restriction * 1.2
      AND NOT EXISTS (SELECT 1 FROM dbo.Alerte a
                      WHERE a.id_zone = z.id_zone AND a.categorie = 'SURCONSOMMATION' AND a.traitee = 0
                        AND a.date_concernee > DATEADD(DAY, -7, i.date_conso));
END;
GO

-- 5.4 INSTEAD OF : l'historique des barrages ne peut pas être supprimé
CREATE OR ALTER TRIGGER dbo.trg_MesureBarrage_ProtegerHistorique
ON dbo.Mesure_Barrage
INSTEAD OF DELETE
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.Journal_Operation (operation, details)
    SELECT 'SUPPRESSION_REFUSEE', CONCAT(N'Tentative de suppression de ', COUNT(*), N' mesure(s) de barrage')
    FROM deleted
    HAVING COUNT(*) > 0;

    RAISERROR (N'Suppression interdite : l''historique des barrages est protégé (voir Journal_Operation).', 10, 1);
END;
GO

/* =====================================================================================
   6. PROCÉDURES STOCKÉES
   ===================================================================================== */

-- 6.1 Saisie d'un relevé de pluie (MERGE = insertion ou mise à jour)
CREATE OR ALTER PROCEDURE dbo.sp_AjouterMesurePluie
    @id_station    INT,
    @date          DATE,
    @pluie_mm      DECIMAL(6,2),
    @temperature_c DECIMAL(4,1) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @pluie_mm < 0 OR @pluie_mm > 500
        THROW 50010, N'Valeur de pluie invalide (doit être entre 0 et 500 mm).', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Station_Meteo WHERE id_station = @id_station)
        THROW 50011, N'Station météo introuvable.', 1;

    MERGE dbo.Pluviometrie AS cible
    USING (SELECT @id_station AS id_station, @date AS date_mesure) AS source
       ON cible.id_station = source.id_station AND cible.date_mesure = source.date_mesure
    WHEN MATCHED THEN
        UPDATE SET pluie_mm = @pluie_mm, temperature_c = @temperature_c
    WHEN NOT MATCHED THEN
        INSERT (id_station, date_mesure, pluie_mm, temperature_c)
        VALUES (@id_station, @date, @pluie_mm, @temperature_c);
END;
GO

-- 6.2 Saisie de la consommation d'une zone
CREATE OR ALTER PROCEDURE dbo.sp_EnregistrerConsommation
    @id_zone   INT,
    @date      DATE,
    @volume_m3 DECIMAL(14,2)
AS
BEGIN
    SET NOCOUNT ON;
    IF @volume_m3 < 0
        THROW 50020, N'Le volume consommé doit être positif.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Zone_Consommation WHERE id_zone = @id_zone)
        THROW 50021, N'Zone de consommation introuvable.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Consommation_Quotidienne WHERE id_zone = @id_zone AND date_conso = @date)
        THROW 50022, N'La consommation de cette zone est déjà saisie pour cette date.', 1;

    INSERT INTO dbo.Consommation_Quotidienne (id_zone, date_conso, volume_m3)
    VALUES (@id_zone, @date, @volume_m3);
END;
GO

-- 6.3 Mesure quotidienne d'un barrage : bilan hydrique dans une TRANSACTION
--     volume(J) = volume(J-1) + apports - lâchers - évaporation
CREATE OR ALTER PROCEDURE dbo.sp_AjouterMesureBarrage
    @id_barrage      INT,
    @date            DATE,
    @apport_mm3      DECIMAL(12,4),
    @lacher_mm3      DECIMAL(12,4),
    @evaporation_mm3 DECIMAL(12,4) = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @volume DECIMAL(14,4), @capacite DECIMAL(10,2), @derniere_date DATE,
            @deversement DECIMAL(12,4) = 0;

    BEGIN TRY
        IF @apport_mm3 < 0 OR @lacher_mm3 < 0 OR @evaporation_mm3 < 0
            THROW 50030, N'Les volumes ne peuvent pas être négatifs.', 1;

        BEGIN TRANSACTION;

        -- UPDLOCK + HOLDLOCK : personne d'autre ne modifie ce barrage pendant le calcul
        SELECT @volume = volume_actuel_mm3, @capacite = capacite_mm3
        FROM dbo.Barrage WITH (UPDLOCK, HOLDLOCK)
        WHERE id_barrage = @id_barrage;

        IF @volume IS NULL
            THROW 50031, N'Barrage introuvable.', 1;

        SELECT @derniere_date = MAX(date_mesure) FROM dbo.Mesure_Barrage WHERE id_barrage = @id_barrage;
        IF @derniere_date IS NOT NULL AND @date <= @derniere_date
            THROW 50032, N'La date doit être postérieure à la dernière mesure du barrage.', 1;

        SET @volume = @volume + @apport_mm3 - @lacher_mm3 - @evaporation_mm3;

        IF @volume > @capacite              -- barrage plein : l'excédent passe par l'évacuateur de crue
        BEGIN
            SET @deversement = @volume - @capacite;
            SET @volume = @capacite;
        END;

        IF @volume < 0                      -- barrage vide : on ne peut pas lâcher plus que le stock
        BEGIN
            SET @lacher_mm3 = CASE WHEN @lacher_mm3 + @volume > 0 THEN @lacher_mm3 + @volume ELSE 0 END;
            SET @volume = 0;
        END;

        INSERT INTO dbo.Mesure_Barrage (id_barrage, date_mesure, volume_mm3, apport_mm3,
                                        lacher_mm3, evaporation_mm3, deversement_mm3)
        VALUES (@id_barrage, @date, @volume, @apport_mm3, @lacher_mm3, @evaporation_mm3, @deversement);

        UPDATE dbo.Barrage SET volume_actuel_mm3 = @volume WHERE id_barrage = @id_barrage;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

-- 6.4 Allocation exceptionnelle d'eau d'un barrage vers une zone (TRANSACTION + règle de priorité)
--     Règle : l'eau potable (zones urbaines) peut descendre jusqu'à 5 % ;
--             l'irrigation et l'industrie s'arrêtent au seuil critique du barrage.
CREATE OR ALTER PROCEDURE dbo.sp_AllouerEau
    @id_barrage INT,
    @id_zone    INT,
    @volume_m3  DECIMAL(14,2),
    @date       DATE
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @volume_mm3 DECIMAL(14,4), @capacite DECIMAL(10,2), @seuil_critique DECIMAL(5,2),
            @type_zone VARCHAR(20), @plancher_mm3 DECIMAL(14,4),
            @nom_barrage NVARCHAR(100), @nom_zone NVARCHAR(100), @msg NVARCHAR(400);

    BEGIN TRY
        IF @volume_m3 <= 0
            THROW 50040, N'Le volume demandé doit être positif.', 1;
        IF NOT EXISTS (SELECT 1 FROM dbo.Barrage_Zone WHERE id_barrage = @id_barrage AND id_zone = @id_zone)
            THROW 50041, N'Ce barrage ne dessert pas cette zone.', 1;

        SELECT @type_zone = type_zone, @nom_zone = nom
        FROM dbo.Zone_Consommation WHERE id_zone = @id_zone;

        BEGIN TRANSACTION;

        SELECT @volume_mm3 = volume_actuel_mm3, @capacite = capacite_mm3,
               @seuil_critique = seuil_critique_pct, @nom_barrage = nom
        FROM dbo.Barrage WITH (UPDLOCK, HOLDLOCK)
        WHERE id_barrage = @id_barrage;

        SET @plancher_mm3 = @capacite * CASE WHEN @type_zone = 'Urbaine' THEN 5 ELSE @seuil_critique END / 100.0;

        IF @volume_mm3 - @volume_m3 / 1000000.0 < @plancher_mm3
        BEGIN
            SET @msg = CONCAT(N'Allocation refusée : ', @nom_barrage, N' passerait sous son plancher de ',
                              CAST(@plancher_mm3 AS DECIMAL(10,2)), N' Mm³ (zone ', @type_zone, N').');
            THROW 50042, @msg, 1;
        END;

        UPDATE dbo.Barrage
        SET volume_actuel_mm3 = volume_actuel_mm3 - @volume_m3 / 1000000.0
        WHERE id_barrage = @id_barrage;

        INSERT INTO dbo.Allocation_Eau (id_barrage, id_zone, date_allocation, volume_m3)
        VALUES (@id_barrage, @id_zone, @date, @volume_m3);

        INSERT INTO dbo.Journal_Operation (operation, details)
        VALUES ('ALLOCATION', CONCAT(FORMAT(@volume_m3, 'N0'), N' m³ de ', @nom_barrage, N' vers ', @nom_zone));

        COMMIT TRANSACTION;

        SELECT N'Allocation acceptée' AS resultat, @nom_barrage AS barrage, @nom_zone AS zone,
               @volume_m3 AS volume_m3, dbo.fn_TauxRemplissage(@id_barrage) AS taux_apres_pct;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        -- le journal est écrit APRÈS le rollback, donc il est conservé
        INSERT INTO dbo.Journal_Operation (operation, details)
        VALUES ('ALLOCATION_REFUSEE', LEFT(ERROR_MESSAGE(), 500));
        THROW;
    END CATCH;
END;
GO

-- 6.5 Détection automatique (CURSEUR) : sécheresse par région + autonomie des barrages
CREATE OR ALTER PROCEDURE dbo.sp_GenererAlertes
    @date DATE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @id_region INT, @nom_region NVARCHAR(100), @indice DECIMAL(6,2);
    DECLARE @id_barrage INT, @nom_barrage NVARCHAR(100), @jours INT;

    /* a) Sécheresse : on parcourt les régions une par une */
    DECLARE cur_regions CURSOR LOCAL FAST_FORWARD FOR
        SELECT id_region, nom FROM dbo.Region;
    OPEN cur_regions;
    FETCH NEXT FROM cur_regions INTO @id_region, @nom_region;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @indice = dbo.fn_IndiceSecheresse(@id_region, @date);

        IF @indice IS NOT NULL AND @indice < 80
           AND NOT EXISTS (SELECT 1 FROM dbo.Alerte
                           WHERE id_region = @id_region AND categorie = 'SECHERESSE' AND date_concernee = @date)
            INSERT INTO dbo.Alerte (date_concernee, categorie, niveau, id_region, message)
            VALUES (@date, 'SECHERESSE', CASE WHEN @indice < 50 THEN 'Critique' ELSE 'Attention' END, @id_region,
                    CONCAT(N'Région ', @nom_region, N' : pluie des 30 derniers jours = ', @indice, N' % de la normale.'));

        FETCH NEXT FROM cur_regions INTO @id_region, @nom_region;
    END;
    CLOSE cur_regions;
    DEALLOCATE cur_regions;

    /* b) Autonomie : combien de jours d'eau reste-t-il dans chaque barrage ? */
    DECLARE cur_barrages CURSOR LOCAL FAST_FORWARD FOR
        SELECT id_barrage, nom FROM dbo.Barrage;
    OPEN cur_barrages;
    FETCH NEXT FROM cur_barrages INTO @id_barrage, @nom_barrage;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @jours = dbo.fn_JoursAutonomie(@id_barrage);

        IF @jours IS NOT NULL AND @jours < 180
           AND NOT EXISTS (SELECT 1 FROM dbo.Alerte
                           WHERE id_barrage = @id_barrage AND categorie = 'AUTONOMIE_FAIBLE' AND date_concernee = @date)
            INSERT INTO dbo.Alerte (date_concernee, categorie, niveau, id_region, id_barrage, message)
            SELECT @date, 'AUTONOMIE_FAIBLE', CASE WHEN @jours < 90 THEN 'Critique' ELSE 'Attention' END,
                   id_region, id_barrage,
                   CONCAT(N'Barrage ', @nom_barrage, N' : environ ', @jours, N' jours d''eau sans nouvelles pluies.')
            FROM dbo.Barrage WHERE id_barrage = @id_barrage;

        FETCH NEXT FROM cur_barrages INTO @id_barrage, @nom_barrage;
    END;
    CLOSE cur_barrages;
    DEALLOCATE cur_barrages;

    /* c) Résultat : les alertes actives, les plus graves d'abord */
    SELECT TOP (20) id_alerte, date_concernee, categorie, niveau, region, barrage, zone, message
    FROM dbo.vw_AlertesActives
    ORDER BY CASE niveau WHEN 'Critique' THEN 1 WHEN 'Attention' THEN 2 ELSE 3 END, date_concernee DESC;
END;
GO

-- 6.6 Plan de rationnement automatique selon l'état des barrages (TRANSACTION + OUTPUT)
--     Barrage CRITIQUE : agriculture 50 %, industrie 80 %, eau potable 90 %
--     Barrage ALERTE   : agriculture 70 %, industrie 90 %, eau potable 100 %
--     Barrage NORMAL   : levée des restrictions
CREATE OR ALTER PROCEDURE dbo.sp_PlanRationnement
    @id_region INT,
    @date      DATE
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @changements TABLE (id_zone INT, ancien_coef DECIMAL(3,2), nouveau_coef DECIMAL(3,2));

    BEGIN TRY
        BEGIN TRANSACTION;

        WITH etat_zone AS (
            SELECT bz.id_zone,
                   MAX(CASE dbo.fn_EtatBarrage(bz.id_barrage)
                           WHEN 'CRITIQUE' THEN 2 WHEN 'ALERTE' THEN 1 ELSE 0 END) AS gravite
            FROM dbo.Barrage_Zone bz
            JOIN dbo.Zone_Consommation z ON z.id_zone = bz.id_zone
            WHERE z.id_region = @id_region
            GROUP BY bz.id_zone
        )
        UPDATE z
        SET z.coef_restriction =
            CASE e.gravite
                WHEN 2 THEN CASE z.type_zone WHEN 'Agricole' THEN 0.50 WHEN 'Industrielle' THEN 0.80 ELSE 0.90 END
                WHEN 1 THEN CASE z.type_zone WHEN 'Agricole' THEN 0.70 WHEN 'Industrielle' THEN 0.90 ELSE 1.00 END
                ELSE 1.00
            END
        OUTPUT inserted.id_zone, deleted.coef_restriction, inserted.coef_restriction
        INTO @changements (id_zone, ancien_coef, nouveau_coef)
        FROM dbo.Zone_Consommation z
        JOIN etat_zone e ON e.id_zone = z.id_zone;

        INSERT INTO dbo.Alerte (date_concernee, categorie, niveau, id_region, id_zone, message)
        SELECT @date, 'RATIONNEMENT', 'Info', z.id_region, z.id_zone,
               CONCAT(N'Zone ', z.nom, N' : quota passé de ', CAST(c.ancien_coef * 100 AS INT), N' % à ',
                      CAST(c.nouveau_coef * 100 AS INT), N' % du besoin de référence.')
        FROM @changements c
        JOIN dbo.Zone_Consommation z ON z.id_zone = c.id_zone
        WHERE c.ancien_coef <> c.nouveau_coef;

        INSERT INTO dbo.Journal_Operation (operation, details)
        SELECT 'RATIONNEMENT', CONCAT(COUNT(*), N' zone(s) modifiée(s) dans la région ', @id_region)
        FROM @changements WHERE ancien_coef <> nouveau_coef;

        COMMIT TRANSACTION;

        SELECT z.nom AS zone, z.type_zone, c.ancien_coef, c.nouveau_coef,
               CAST(z.besoin_ref_m3_jour * (c.ancien_coef - c.nouveau_coef) AS DECIMAL(14,0)) AS eau_economisee_m3_jour
        FROM @changements c
        JOIN dbo.Zone_Consommation z ON z.id_zone = c.id_zone;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

-- 6.7 L'EAU DE MER : combien faut-il dessaler demain ? (paramètres OUTPUT)
--     besoin prévu (réseau de neurones, sinon moyenne 7 jours)
--   - ce que les barrages peuvent fournir (réduit si ALERTE / CRITIQUE)
--   = déficit à couvrir par le dessalement (limité par la capacité des stations)
CREATE OR ALTER PROCEDURE dbo.sp_PlanifierDessalement
    @id_region             INT,
    @date_cible            DATE,
    @volume_recommande_m3  DECIMAL(14,2) OUTPUT,
    @cout_estime_dh        DECIMAL(16,2) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @besoins TABLE (id_zone INT PRIMARY KEY, besoin_m3 DECIMAL(14,2), source_besoin VARCHAR(20));
    DECLARE @besoin_total DECIMAL(14,2), @dispo_barrages DECIMAL(14,2),
            @capacite_totale DECIMAL(14,2), @deficit DECIMAL(14,2);

    INSERT INTO @besoins (id_zone, besoin_m3, source_besoin)
    SELECT z.id_zone,
           COALESCE(p.valeur, dbo.fn_ConsommationMoyenne(z.id_zone, DATEADD(DAY, -1, @date_cible), 7)),
           CASE WHEN p.valeur IS NULL THEN 'MOYENNE_7_JOURS' ELSE 'RESEAU_NEURONES' END
    FROM dbo.Zone_Consommation z
    OUTER APPLY (SELECT TOP (1) pr.valeur
                 FROM dbo.Prevision_IA pr
                 WHERE pr.type_prevision = 'CONSOMMATION' AND pr.id_objet = z.id_zone
                   AND pr.date_cible = @date_cible
                 ORDER BY pr.date_generation DESC) p
    WHERE z.id_region = @id_region;

    SELECT @besoin_total = ISNULL(SUM(besoin_m3), 0) FROM @besoins;

    SELECT @dispo_barrages = ISNULL(SUM(b.besoin_m3 * bz.part_pct / 100.0 *
               CASE dbo.fn_EtatBarrage(bz.id_barrage) WHEN 'CRITIQUE' THEN 0.5 WHEN 'ALERTE' THEN 0.8 ELSE 1.0 END), 0)
    FROM @besoins b
    JOIN dbo.Barrage_Zone bz ON bz.id_zone = b.id_zone;

    SELECT @capacite_totale = ISNULL(SUM(capacite_m3_jour), 0)
    FROM dbo.Station_Dessalement WHERE id_region = @id_region;

    SET @deficit = @besoin_total - @dispo_barrages;
    SET @volume_recommande_m3 = CASE WHEN @deficit <= 0 THEN 0
                                     WHEN @deficit > @capacite_totale THEN @capacite_totale
                                     ELSE @deficit END;
    BEGIN TRY
        BEGIN TRANSACTION;
        -- on remplace l'ancien planning de cette date
        DELETE pd
        FROM dbo.Production_Dessalement pd
        JOIN dbo.Station_Dessalement sd ON sd.id_station_dess = pd.id_station_dess
        WHERE sd.id_region = @id_region AND pd.date_prod = @date_cible AND pd.statut = 'Planifiee';

        IF @volume_recommande_m3 > 0
            INSERT INTO dbo.Production_Dessalement (id_station_dess, date_prod, volume_m3, statut)
            SELECT id_station_dess, @date_cible,
                   CAST(@volume_recommande_m3 * capacite_m3_jour / @capacite_totale AS DECIMAL(12,2)), 'Planifiee'
            FROM dbo.Station_Dessalement
            WHERE id_region = @id_region;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SELECT @cout_estime_dh = ISNULL(SUM(pd.volume_m3 * sd.cout_m3_dh), 0)
    FROM dbo.Production_Dessalement pd
    JOIN dbo.Station_Dessalement sd ON sd.id_station_dess = pd.id_station_dess
    WHERE sd.id_region = @id_region AND pd.date_prod = @date_cible AND pd.statut = 'Planifiee';

    SELECT r.nom                     AS region,
           @date_cible               AS date_cible,
           @besoin_total             AS besoin_prevu_m3,
           (SELECT MAX(source_besoin) FROM @besoins) AS source_prevision,
           CAST(@dispo_barrages AS DECIMAL(14,0)) AS fourni_par_barrages_m3,
           @deficit                  AS deficit_m3,
           @capacite_totale          AS capacite_dessalement_m3,
           @volume_recommande_m3     AS dessalement_planifie_m3,
           CASE WHEN @deficit > @capacite_totale THEN @deficit - @capacite_totale ELSE 0 END AS deficit_restant_m3,
           @cout_estime_dh           AS cout_estime_dh,
           CASE WHEN @deficit <= 0 THEN N'Pas de dessalement supplémentaire nécessaire'
                WHEN @deficit <= @capacite_totale THEN N'Déficit couvert par le dessalement'
                ELSE N'Capacité insuffisante : rationnement + nappes + transfert d''eau' END AS decision
    FROM dbo.Region r
    WHERE r.id_region = @id_region;
END;
GO

-- 6.8 Rapport mensuel (plusieurs résultats : fenêtres, RANK, PIVOT)
CREATE OR ALTER PROCEDURE dbo.sp_RapportMensuel
    @annee INT,
    @mois  INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @debut DATE = DATEFROMPARTS(@annee, @mois, 1);
    DECLARE @fin   DATE = EOMONTH(@debut);

    -- a) Pluie du mois vs normale
    SELECT r.nom AS region,
           p.pluie_mm AS pluie_mois_mm,
           n.pluie_normale_mm,
           CAST(p.pluie_mm * 100.0 / NULLIF(n.pluie_normale_mm, 0) AS DECIMAL(6,1)) AS pct_normale
    FROM dbo.Region r
    JOIN dbo.Normale_Pluie n ON n.id_region = r.id_region AND n.mois = @mois
    CROSS APPLY (SELECT dbo.fn_PluieCumulee(r.id_region, @debut, @fin) AS pluie_mm) p;

    -- b) Barrages : volume début / fin de mois (FIRST_VALUE / LAST_VALUE), apports, lâchers
    WITH m AS (
        SELECT mb.id_barrage, mb.apport_mm3, mb.lacher_mm3, mb.evaporation_mm3,
               FIRST_VALUE(mb.volume_mm3) OVER (PARTITION BY mb.id_barrage ORDER BY mb.date_mesure
                                                ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) AS vol_debut,
               LAST_VALUE(mb.volume_mm3)  OVER (PARTITION BY mb.id_barrage ORDER BY mb.date_mesure
                                                ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) AS vol_fin
        FROM dbo.Mesure_Barrage mb
        WHERE mb.date_mesure BETWEEN @debut AND @fin
    )
    SELECT b.nom AS barrage,
           CAST(MIN(m.vol_debut) AS DECIMAL(10,2))                     AS volume_debut_mm3,
           CAST(MIN(m.vol_fin) AS DECIMAL(10,2))                       AS volume_fin_mm3,
           CAST(MIN(m.vol_fin) - MIN(m.vol_debut) AS DECIMAL(10,2))    AS variation_mm3,
           CAST(SUM(m.apport_mm3) AS DECIMAL(10,2))                    AS apports_mm3,
           CAST(SUM(m.lacher_mm3) AS DECIMAL(10,2))                    AS lachers_mm3,
           CAST(SUM(m.evaporation_mm3) AS DECIMAL(10,2))               AS evaporation_mm3,
           CAST(MIN(m.vol_fin) * 100.0 / b.capacite_mm3 AS DECIMAL(5,2)) AS taux_fin_pct
    FROM m
    JOIN dbo.Barrage b ON b.id_barrage = m.id_barrage
    GROUP BY b.nom, b.capacite_mm3;

    -- c) Consommation par zone + classement
    SELECT z.nom AS zone, z.type_zone,
           SUM(c.volume_m3)                              AS total_m3,
           CAST(AVG(c.volume_m3) AS DECIMAL(14,0))       AS moyenne_jour_m3,
           MAX(c.volume_m3)                              AS pic_m3,
           CAST(AVG(c.volume_m3) * 1000.0 / NULLIF(z.population, 0) AS DECIMAL(8,1)) AS litres_hab_jour,
           RANK() OVER (ORDER BY SUM(c.volume_m3) DESC)  AS rang
    FROM dbo.Consommation_Quotidienne c
    JOIN dbo.Zone_Consommation z ON z.id_zone = c.id_zone
    WHERE c.date_conso BETWEEN @debut AND @fin
    GROUP BY z.nom, z.type_zone, z.population;

    -- d) Eau de mer : production, énergie, coût
    SELECT sd.nom AS station,
           SUM(pd.volume_m3)                        AS production_m3,
           SUM(pd.volume_m3 * sd.energie_kwh_m3)    AS energie_kwh,
           SUM(pd.volume_m3 * sd.cout_m3_dh)        AS cout_dh,
           CAST(SUM(pd.volume_m3) * 100.0 / (sd.capacite_m3_jour * DAY(@fin)) AS DECIMAL(5,1)) AS taux_utilisation_pct
    FROM dbo.Production_Dessalement pd
    JOIN dbo.Station_Dessalement sd ON sd.id_station_dess = pd.id_station_dess
    WHERE pd.statut = 'Realisee' AND pd.date_prod BETWEEN @debut AND @fin
    GROUP BY sd.nom, sd.capacite_m3_jour;

    -- e) Alertes du mois par catégorie et niveau (PIVOT)
    SELECT categorie, [Info], [Attention], [Critique]
    FROM (SELECT categorie, niveau, id_alerte
          FROM dbo.Alerte
          WHERE date_concernee BETWEEN @debut AND @fin) src
    PIVOT (COUNT(id_alerte) FOR niveau IN ([Info], [Attention], [Critique])) pvt;
END;
GO

-- 6.9 Export des données pour le réseau de neurones n°1 (consommation) : fonctions de fenêtre LAG / AVG OVER
CREATE OR ALTER PROCEDURE dbo.sp_ExporterDonneesIA_Consommation
AS
BEGIN
    SET NOCOUNT ON;
    WITH meteo AS (
        SELECT s.id_region, p.date_mesure,
               AVG(p.temperature_c) AS temp_moy,
               AVG(p.pluie_mm)      AS pluie_moy
        FROM dbo.Pluviometrie p
        JOIN dbo.Station_Meteo s ON s.id_station = p.id_station
        GROUP BY s.id_region, p.date_mesure
    )
    SELECT c.id_zone,
           z.nom                                          AS nom_zone,
           z.type_zone,
           z.besoin_ref_m3_jour,
           c.date_conso,
           DATEDIFF(DAY, '19000101', c.date_conso) % 7    AS jour_semaine,   -- 0 = lundi ... 6 = dimanche
           MONTH(c.date_conso)                            AS mois,
           CAST(m.temp_moy  AS DECIMAL(5,2))              AS temp_moy,
           CAST(m.pluie_moy AS DECIMAL(6,2))              AS pluie_moy,
           LAG(c.volume_m3, 1) OVER (PARTITION BY c.id_zone ORDER BY c.date_conso) AS conso_j1,
           LAG(c.volume_m3, 7) OVER (PARTITION BY c.id_zone ORDER BY c.date_conso) AS conso_j7,
           AVG(c.volume_m3)    OVER (PARTITION BY c.id_zone ORDER BY c.date_conso
                                     ROWS BETWEEN 7 PRECEDING AND 1 PRECEDING)     AS conso_moy7,
           c.volume_m3                                                             -- valeur à prédire
    FROM dbo.Consommation_Quotidienne c
    JOIN dbo.Zone_Consommation z ON z.id_zone = c.id_zone
    JOIN meteo m ON m.id_region = z.id_region AND m.date_mesure = c.date_conso
    ORDER BY c.date_conso, c.id_zone;
END;
GO

-- 6.10 Export des données pour le réseau de neurones n°2 (apports du barrage : pluie + neige)
CREATE OR ALTER PROCEDURE dbo.sp_ExporterDonneesIA_Barrage
    @id_barrage INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SELECT mb.id_barrage,
           b.nom                                AS nom_barrage,
           mb.date_mesure,
           CAST(ISNULL(met.pluie_moy, 0) AS DECIMAL(6,2)) AS pluie_mm,
           CAST(met.temp_moy AS DECIMAL(5,2))   AS temperature_c,
           ISNULL(en.epaisseur_cm, 0)           AS neige_cm,
           en.temperature_c                     AS temp_montagne_c,
           mb.apport_mm3, mb.lacher_mm3, mb.evaporation_mm3, mb.volume_mm3,
           CAST(mb.volume_mm3 * 100.0 / b.capacite_mm3 AS DECIMAL(5,2)) AS taux_pct
    FROM dbo.Mesure_Barrage mb
    JOIN dbo.Barrage b ON b.id_barrage = mb.id_barrage
    OUTER APPLY (SELECT AVG(p.pluie_mm) AS pluie_moy, AVG(p.temperature_c) AS temp_moy
                 FROM dbo.Pluviometrie p
                 JOIN dbo.Station_Meteo s ON s.id_station = p.id_station
                 WHERE s.id_region = b.id_region AND p.date_mesure = mb.date_mesure) met
    LEFT JOIN dbo.Enneigement en ON en.id_montagne = b.id_montagne AND en.date_mesure = mb.date_mesure
    WHERE @id_barrage IS NULL OR mb.id_barrage = @id_barrage
    ORDER BY mb.id_barrage, mb.date_mesure;
END;
GO

-- 6.11 Enregistrement d'une prévision calculée par Python (MERGE)
CREATE OR ALTER PROCEDURE dbo.sp_EnregistrerPrevision
    @type_prevision VARCHAR(20),
    @id_objet       INT,
    @date_cible     DATE,
    @valeur         DECIMAL(16,4),
    @modele         VARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    MERGE dbo.Prevision_IA AS cible
    USING (SELECT @type_prevision AS t, @id_objet AS o, @date_cible AS d, @modele AS m) AS src
       ON cible.type_prevision = src.t AND cible.id_objet = src.o
      AND cible.date_cible = src.d AND cible.modele = src.m
    WHEN MATCHED THEN
        UPDATE SET valeur = @valeur, date_generation = SYSDATETIME()
    WHEN NOT MATCHED THEN
        INSERT (type_prevision, id_objet, date_cible, valeur, modele)
        VALUES (@type_prevision, @id_objet, @date_cible, @valeur, @modele);
END;
GO

-- 6.12 Simulation de données réalistes (WHILE + aléatoire + une transaction par jour)
--      @facteur_pluie : 1 = année normale, 0.5 = année sèche, 1.5 = année humide
CREATE OR ALTER PROCEDURE dbo.sp_SimulerDonnees
    @date_debut    DATE,
    @nb_jours      INT,
    @facteur_pluie DECIMAL(4,2) = 1.00
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @i INT = 0, @d DATE, @mois TINYINT, @jour_sem INT, @temp_base DECIMAL(5,2);
    DECLARE @id_b INT, @apport DECIMAL(12,4), @lacher DECIMAL(12,4), @evap DECIMAL(12,4);

    WHILE @i < @nb_jours
    BEGIN
        SET @d = DATEADD(DAY, @i, @date_debut);
        SET @mois = MONTH(@d);
        SET @jour_sem = DATEDIFF(DAY, '19000101', @d) % 7;             -- 0 = lundi ... 6 = dimanche
        SET @temp_base = 19 + 8 * SIN(2 * PI() * (DATEPART(DAYOFYEAR, @d) - 110) / 365.0);

        BEGIN TRY
            BEGIN TRANSACTION;                       -- une journée = tout ou rien

            /* 1) PLUIE + TEMPÉRATURE de chaque station */
            INSERT INTO dbo.Pluviometrie (id_station, date_mesure, pluie_mm, temperature_c)
            SELECT s.id_station, @d,
                   CASE WHEN s.alea_pluie < 0.30
                        THEN CAST(n.pluie_normale_mm / 9.0 * (0.2 + 1.6 * s.alea_quantite)
                                  * @facteur_pluie * (1 + s.altitude_m / 2000.0) AS DECIMAL(6,2))
                        ELSE 0 END,
                   CAST(@temp_base - s.altitude_m * 0.0065 + (s.alea_temp * 6 - 3) AS DECIMAL(4,1))
            FROM (SELECT sm.id_station, sm.id_region, sm.altitude_m,
                         ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS alea_pluie,
                         ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS alea_quantite,
                         ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS alea_temp
                  FROM dbo.Station_Meteo sm) s
            JOIN dbo.Normale_Pluie n ON n.id_region = s.id_region AND n.mois = @mois
            WHERE NOT EXISTS (SELECT 1 FROM dbo.Pluviometrie p
                              WHERE p.id_station = s.id_station AND p.date_mesure = @d);

            /* 2) NEIGE : accumulation s'il fait froid, fonte si température > 0 °C */
            INSERT INTO dbo.Enneigement (id_montagne, date_mesure, epaisseur_cm, surface_enneigee_km2, temperature_c)
            SELECT m.id_montagne, @d, e.epaisseur,
                   CAST(m.surface_bassin_km2 * 0.4 *
                        CASE WHEN e.epaisseur >= 50 THEN 1.0 ELSE e.epaisseur / 50.0 END AS DECIMAL(10,2)),
                   t.temp
            FROM dbo.Montagne m
            CROSS APPLY (SELECT CAST(@temp_base - m.altitude_max_m * 0.0065 * 0.7 AS DECIMAL(4,1)) AS temp) t
            CROSS APPLY (SELECT ISNULL(AVG(p.pluie_mm), 0) AS pluie
                         FROM dbo.Pluviometrie p
                         JOIN dbo.Station_Meteo s ON s.id_station = p.id_station
                         WHERE s.id_region = m.id_region AND p.date_mesure = @d) pr
            OUTER APPLY (SELECT en.epaisseur_cm
                         FROM dbo.Enneigement en
                         WHERE en.id_montagne = m.id_montagne AND en.date_mesure = DATEADD(DAY, -1, @d)) hier
            CROSS APPLY (SELECT CAST(CASE WHEN v.val < 0 THEN 0 ELSE v.val END AS DECIMAL(6,2)) AS epaisseur
                         FROM (SELECT ISNULL(hier.epaisseur_cm, 0)
                                    + CASE WHEN t.temp < 2 THEN pr.pluie * 0.5 ELSE 0 END
                                    - CASE WHEN t.temp > 0 THEN t.temp * 0.8   ELSE 0 END AS val) v) e
            WHERE NOT EXISTS (SELECT 1 FROM dbo.Enneigement x
                              WHERE x.id_montagne = m.id_montagne AND x.date_mesure = @d);

            /* 3) CONSOMMATION QUOTIDIENNE (dépend de la chaleur, du week-end, de la pluie, du rationnement) */
            INSERT INTO dbo.Consommation_Quotidienne (id_zone, date_conso, volume_m3)
            SELECT z.id_zone, @d,
                   CAST(z.besoin_ref_m3_jour * z.coef_restriction * f.facteur * (0.95 + 0.10 * z.alea) AS DECIMAL(14,2))
            FROM (SELECT zc.id_zone, zc.id_region, zc.type_zone, zc.besoin_ref_m3_jour, zc.coef_restriction,
                         ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS alea
                  FROM dbo.Zone_Consommation zc) z
            CROSS APPLY (SELECT ISNULL(AVG(p.temperature_c), 18) AS temp, ISNULL(AVG(p.pluie_mm), 0) AS pluie
                         FROM dbo.Pluviometrie p
                         JOIN dbo.Station_Meteo s ON s.id_station = p.id_station
                         WHERE s.id_region = z.id_region AND p.date_mesure = @d) m
            CROSS APPLY (SELECT CASE z.type_zone
                                    WHEN 'Urbaine'      THEN (0.85 + 0.012 * (m.temp - 18))
                                                             * CASE WHEN @jour_sem >= 5 THEN 0.93 ELSE 1.0 END
                                    WHEN 'Industrielle' THEN CASE WHEN @jour_sem >= 5 THEN 0.60 ELSE 1.0 END
                                    ELSE (0.60 + 0.04 * (m.temp - 18))
                                         * CASE WHEN m.pluie > 5 THEN 0.4 ELSE 1.0 END   -- il pleut : on irrigue moins
                                END AS brut) fb
            CROSS APPLY (SELECT CASE WHEN fb.brut < 0.15 THEN 0.15 ELSE fb.brut END AS facteur) f
            WHERE NOT EXISTS (SELECT 1 FROM dbo.Consommation_Quotidienne c
                              WHERE c.id_zone = z.id_zone AND c.date_conso = @d);

            /* 4) EAU DE MER : production des stations de dessalement (75 à 95 % de la capacité) */
            INSERT INTO dbo.Production_Dessalement (id_station_dess, date_prod, volume_m3, statut)
            SELECT sd.id_station_dess, @d, CAST(sd.capacite_m3_jour * (0.75 + 0.20 * sd.alea) AS DECIMAL(12,2)), 'Realisee'
            FROM (SELECT x.id_station_dess, x.capacite_m3_jour,
                         ABS(CHECKSUM(NEWID()) % 1000) / 1000.0 AS alea
                  FROM dbo.Station_Dessalement x) sd
            WHERE NOT EXISTS (SELECT 1 FROM dbo.Production_Dessalement p
                              WHERE p.id_station_dess = sd.id_station_dess AND p.date_prod = @d AND p.statut = 'Realisee');

            /* 5) BARRAGES : apports (pluie + neige + sources), lâchers (= consommation servie), évaporation */
            SET @id_b = (SELECT MIN(id_barrage) FROM dbo.Barrage);
            WHILE @id_b IS NOT NULL
            BEGIN
                IF NOT EXISTS (SELECT 1 FROM dbo.Mesure_Barrage WHERE id_barrage = @id_b AND date_mesure >= @d)
                BEGIN
                    SELECT @apport = CAST(
                               dbo.fn_PluieCumulee(b.id_region, DATEADD(DAY, -2, @d), @d) / 3.0
                                   * b.surface_bassin_km2 * b.coef_ruissellement / 1000.0   -- mm x km² x coef -> Mm³
                             + dbo.fn_ApportFonteNeige(b.id_montagne, @d)                    -- fonte des neiges
                             + b.surface_bassin_km2 * 0.000005                               -- débit de base
                           AS DECIMAL(12,4)),
                           @evap = CAST(b.volume_actuel_mm3 * 0.0003
                                        * CASE WHEN mt.temp > 0 THEN mt.temp / 20.0 ELSE 0 END AS DECIMAL(12,4))
                    FROM dbo.Barrage b
                    CROSS APPLY (SELECT ISNULL(AVG(p.temperature_c), 15) AS temp
                                 FROM dbo.Pluviometrie p
                                 JOIN dbo.Station_Meteo s ON s.id_station = p.id_station
                                 WHERE s.id_region = b.id_region AND p.date_mesure = @d) mt
                    WHERE b.id_barrage = @id_b;

                    SELECT @lacher = CAST(ISNULL(SUM(c.volume_m3 * bz.part_pct / 100.0), 0) / 1000000.0 AS DECIMAL(12,4))
                    FROM dbo.Barrage_Zone bz
                    JOIN dbo.Consommation_Quotidienne c ON c.id_zone = bz.id_zone AND c.date_conso = @d
                    WHERE bz.id_barrage = @id_b;

                    EXEC dbo.sp_AjouterMesureBarrage @id_b, @d, @apport, @lacher, @evap;
                END;
                SET @id_b = (SELECT MIN(id_barrage) FROM dbo.Barrage WHERE id_barrage > @id_b);
            END;

            COMMIT TRANSACTION;
        END TRY
        BEGIN CATCH
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
            THROW;
        END CATCH;

        SET @i += 1;
        IF @i % 100 = 0
            RAISERROR (N'Simulation : %d jours générés...', 0, 1, @i) WITH NOWAIT;
    END;
END;
GO

/* =====================================================================================
   7. GÉNÉRATION DES DONNÉES : 1 année normale puis 1 année sèche (jusqu'à hier)
      Durée : environ 1 à 3 minutes.
   ===================================================================================== */
DECLARE @hier         DATE = DATEADD(DAY, -1, CAST(GETDATE() AS DATE));
DECLARE @debut_normal DATE = DATEADD(DAY, -729, @hier);
DECLARE @debut_sec    DATE = DATEADD(DAY, -364, @hier);

EXEC dbo.sp_SimulerDonnees @date_debut = @debut_normal, @nb_jours = 365, @facteur_pluie = 1.0;
EXEC dbo.sp_SimulerDonnees @date_debut = @debut_sec,    @nb_jours = 365, @facteur_pluie = 0.6;   -- sécheresse

-- Les alertes de plus de 30 jours sont considérées comme déjà traitées (historique)
UPDATE dbo.Alerte SET traitee = 1 WHERE date_concernee < DATEADD(DAY, -30, @hier);

SELECT (SELECT COUNT(*) FROM dbo.Pluviometrie)             AS releves_pluie,
       (SELECT COUNT(*) FROM dbo.Enneigement)              AS releves_neige,
       (SELECT COUNT(*) FROM dbo.Mesure_Barrage)           AS mesures_barrages,
       (SELECT COUNT(*) FROM dbo.Consommation_Quotidienne) AS lignes_consommation,
       (SELECT COUNT(*) FROM dbo.Production_Dessalement)   AS lignes_dessalement,
       (SELECT COUNT(*) FROM dbo.Alerte)                   AS alertes;
GO

/* =====================================================================================
   8. SCÉNARIOS DE TEST : PROBLÈME -> SOLUTION
   ===================================================================================== */

/* ---------- SCÉNARIO 1 — LA PLUIE --------------------------------------------------
   Problème : pluies irrégulières (sécheresse ou orages violents).
   Solution : indice de sécheresse + trigger d'alerte crue.                            */
DECLARE @hier DATE = DATEADD(DAY, -1, CAST(GETDATE() AS DATE));
DECLARE @auj  DATE = CAST(GETDATE() AS DATE);

SELECT r.nom AS region,
       dbo.fn_PluieCumulee(r.id_region, DATEADD(DAY, -29, @hier), @hier) AS pluie_30_jours_mm,
       dbo.fn_IndiceSecheresse(r.id_region, @hier)                       AS indice_pct_normale,
       CASE WHEN dbo.fn_IndiceSecheresse(r.id_region, @hier) IS NULL THEN N'Saison sèche'
            WHEN dbo.fn_IndiceSecheresse(r.id_region, @hier) < 50     THEN N'Sécheresse sévère'
            WHEN dbo.fn_IndiceSecheresse(r.id_region, @hier) < 80     THEN N'Sécheresse modérée'
            ELSE N'Normal' END                                           AS diagnostic
FROM dbo.Region r;

-- Orage : 72 mm aujourd'hui à Béni Mellal -> le trigger crée une alerte CRUE
DECLARE @station INT = (SELECT id_station FROM dbo.Station_Meteo WHERE nom = N'Béni Mellal');
EXEC dbo.sp_AjouterMesurePluie @id_station = @station, @date = @auj, @pluie_mm = 72, @temperature_c = 12;
SELECT TOP (3) * FROM dbo.vw_AlertesActives WHERE categorie = 'CRUE' ORDER BY id_alerte DESC;
GO

/* ---------- SCÉNARIO 2 — LES BARRAGES ----------------------------------------------
   Problème : remplissage faible, on ne sait pas combien de temps l'eau va durer.
   Solution : vue d'état + autonomie + évolution mensuelle (fenêtre LAG).               */
SELECT * FROM dbo.vw_EtatBarrages ORDER BY taux_pct;

WITH mensuel AS (
    SELECT b.nom AS barrage,
           CONVERT(CHAR(7), mb.date_mesure, 126) AS mois,
           CAST(AVG(mb.volume_mm3 * 100.0 / b.capacite_mm3) AS DECIMAL(5,2)) AS taux_moyen_pct
    FROM dbo.Mesure_Barrage mb
    JOIN dbo.Barrage b ON b.id_barrage = mb.id_barrage
    GROUP BY b.nom, CONVERT(CHAR(7), mb.date_mesure, 126)
)
SELECT barrage, mois, taux_moyen_pct,
       taux_moyen_pct - LAG(taux_moyen_pct) OVER (PARTITION BY barrage ORDER BY mois) AS variation_points
FROM mensuel
ORDER BY barrage, mois;
GO

/* ---------- SCÉNARIO 3 — LA MONTAGNE (neige) ---------------------------------------
   Problème : la neige est une réserve "cachée" ; sa fonte arrive au barrage au printemps.
   Solution : suivi de l'enneigement + calcul de l'apport de fonte (fn_ApportFonteNeige). */
SELECT m.nom AS montagne,
       CONVERT(CHAR(7), e.date_mesure, 126)      AS mois,
       MAX(e.epaisseur_cm)                        AS neige_max_cm,
       CAST(SUM(f.fonte_mm3) AS DECIMAL(10,2))    AS eau_de_fonte_mm3
FROM dbo.Montagne m
JOIN dbo.Enneigement e ON e.id_montagne = m.id_montagne
CROSS APPLY (SELECT dbo.fn_ApportFonteNeige(m.id_montagne, e.date_mesure) AS fonte_mm3) f
GROUP BY m.nom, CONVERT(CHAR(7), e.date_mesure, 126)
HAVING MAX(e.epaisseur_cm) > 0
ORDER BY m.nom, mois;
GO

/* ---------- SCÉNARIO 4 — LA CONSOMMATION QUOTIDIENNE -------------------------------
   Problème : fuites, gaspillage, pics de chaleur.
   Solution : suivi par zone (litres / habitant) + trigger de surconsommation.         */
SELECT TOP (14) * FROM dbo.vw_ConsommationJournaliere
WHERE zone = N'Casablanca' ORDER BY date_conso DESC;

DECLARE @auj  DATE = CAST(GETDATE() AS DATE);
DECLARE @zone INT  = (SELECT id_zone FROM dbo.Zone_Consommation WHERE nom = N'Casablanca');
EXEC dbo.sp_EnregistrerConsommation @id_zone = @zone, @date = @auj, @volume_m3 = 950000;   -- grosse fuite
SELECT TOP (3) * FROM dbo.vw_AlertesActives WHERE categorie = 'SURCONSOMMATION' ORDER BY id_alerte DESC;
GO

/* ---------- SCÉNARIO 5 — BILAN DE LA JOURNÉE ---------------------------------------
   Qui fournit l'eau ? barrages, eau de mer, nappes.                                    */
DECLARE @hier DATE = DATEADD(DAY, -1, CAST(GETDATE() AS DATE));
SELECT * FROM dbo.fn_BilanQuotidien(@hier);
GO

/* ---------- SCÉNARIO 6 — GESTION DE CRISE ------------------------------------------
   Problème : sécheresse + barrage critique.
   Solution : détection automatique (curseur) puis rationnement automatique.            */
DECLARE @hier   DATE = DATEADD(DAY, -1, CAST(GETDATE() AS DATE));
DECLARE @region INT  = (SELECT id_region FROM dbo.Region WHERE nom = N'Souss-Massa');
EXEC dbo.sp_GenererAlertes @date = @hier;
EXEC dbo.sp_PlanRationnement @id_region = @region, @date = @hier;
SELECT nom, type_zone, besoin_ref_m3_jour, coef_restriction FROM dbo.Zone_Consommation;
GO

/* ---------- SCÉNARIO 7 — L'EAU DE MER ----------------------------------------------
   Problème : les barrages ne suffisent plus.
   Solution : la procédure calcule le volume à dessaler demain et son coût (OUTPUT).    */
DECLARE @demain DATE = DATEADD(DAY, 1, CAST(GETDATE() AS DATE));
DECLARE @region INT  = (SELECT id_region FROM dbo.Region WHERE nom = N'Souss-Massa');
DECLARE @volume DECIMAL(14,2), @cout DECIMAL(16,2);

EXEC dbo.sp_PlanifierDessalement @id_region = @region, @date_cible = @demain,
     @volume_recommande_m3 = @volume OUTPUT, @cout_estime_dh = @cout OUTPUT;

SELECT @volume AS volume_a_dessaler_m3, @cout AS cout_dh;
GO

/* ---------- SCÉNARIO 8 — TRANSACTION : priorité à l'eau potable --------------------
   Problème : une demande d'eau peut vider un barrage déjà critique.
   Solution : la transaction est annulée (ROLLBACK) si le plancher de sécurité est dépassé. */
DECLARE @auj   DATE = CAST(GETDATE() AS DATE);
DECLARE @ybt   INT  = (SELECT id_barrage FROM dbo.Barrage WHERE nom = N'Youssef Ben Tachfine');
DECLARE @indus INT  = (SELECT id_zone FROM dbo.Zone_Consommation WHERE nom = N'Zone industrielle Aït Melloul');
DECLARE @ville INT  = (SELECT id_zone FROM dbo.Zone_Consommation WHERE nom = N'Grand Agadir');

BEGIN TRY        -- 8a) demande énorme pour l'industrie -> refusée
    EXEC dbo.sp_AllouerEau @id_barrage = @ybt, @id_zone = @indus, @volume_m3 = 50000000, @date = @auj;
END TRY
BEGIN CATCH
    SELECT N'Refusée' AS resultat, ERROR_NUMBER() AS code, ERROR_MESSAGE() AS message;
END CATCH;

BEGIN TRY        -- 8b) eau potable pour la ville -> acceptée
    EXEC dbo.sp_AllouerEau @id_barrage = @ybt, @id_zone = @ville, @volume_m3 = 20000, @date = @auj;
END TRY
BEGIN CATCH
    SELECT N'Refusée' AS resultat, ERROR_NUMBER() AS code, ERROR_MESSAGE() AS message;
END CATCH;

SELECT TOP (5) * FROM dbo.Journal_Operation ORDER BY id_journal DESC;
GO

/* ---------- SCÉNARIO 9 — SÉCURITÉ DES DONNÉES --------------------------------------
   Problème : suppression accidentelle de l'historique.
   Solution : trigger INSTEAD OF DELETE.                                                */
DELETE FROM dbo.Mesure_Barrage WHERE id_barrage = 1;
SELECT COUNT(*) AS mesures_toujours_presentes FROM dbo.Mesure_Barrage WHERE id_barrage = 1;
GO

/* ---------- SCÉNARIO 10 — RAPPORT MENSUEL ------------------------------------------ */
DECLARE @m DATE = DATEADD(MONTH, -1, CAST(GETDATE() AS DATE));
DECLARE @annee INT = YEAR(@m), @mois INT = MONTH(@m);
EXEC dbo.sp_RapportMensuel @annee = @annee, @mois = @mois;
GO

/* ---------- SCÉNARIO 11 — LIEN AVEC LE DEEP LEARNING -------------------------------
   1) Python appelle ces procédures pour récupérer les données d'entraînement.
   2) Python écrit ses prévisions avec sp_EnregistrerPrevision.
   3) sp_PlanifierDessalement utilise automatiquement ces prévisions : relancer le
      scénario 7 avec @date_cible = la date_cible affichée par Python.                  */
EXEC dbo.sp_ExporterDonneesIA_Consommation;
EXEC dbo.sp_ExporterDonneesIA_Barrage;
-- après exécution du script Python :
SELECT * FROM dbo.Prevision_IA ORDER BY date_generation DESC;
GO

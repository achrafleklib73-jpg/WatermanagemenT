/* =====================================================================================
   SIGIE — Fichier 01 : tables, contraintes, index
   Notions : clés primaires/étrangères, CHECK, DEFAULT, UNIQUE, colonnes calculées,
             tables TEMPORELLES (historique automatique), DYNAMIC DATA MASKING,
             index couvrants, index filtré, index COLUMNSTORE, contrainte ISJSON.
   Unités   : barrages et nappes en Mm³ (millions de m³) ; distribution en m³.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO

/* =====================================================================================
   1. RÉFÉRENTIELS (ref)
   ===================================================================================== */
CREATE TABLE ref.Region (
    id_region   INT IDENTITY(1,1) CONSTRAINT PK_Region PRIMARY KEY,
    code        CHAR(3)       NOT NULL CONSTRAINT UQ_Region_Code UNIQUE,
    nom         NVARCHAR(100) NOT NULL CONSTRAINT UQ_Region_Nom UNIQUE,
    population  INT           NULL
);

CREATE TABLE ref.Normale_Pluie (
    id_region         INT NOT NULL CONSTRAINT FK_Normale_Region REFERENCES ref.Region(id_region),
    mois              TINYINT NOT NULL CONSTRAINT CK_Normale_Mois CHECK (mois BETWEEN 1 AND 12),
    pluie_normale_mm  DECIMAL(6,2) NOT NULL CONSTRAINT CK_Normale_Pluie CHECK (pluie_normale_mm >= 0),
    CONSTRAINT PK_Normale_Pluie PRIMARY KEY (id_region, mois)
);

-- Dimension calendrier : week-ends, jours fériés, Ramadan (influencent la consommation)
CREATE TABLE ref.Calendrier (
    date_jour      DATE        NOT NULL CONSTRAINT PK_Calendrier PRIMARY KEY,
    annee          SMALLINT    NOT NULL,
    mois           TINYINT     NOT NULL,
    jour_semaine   TINYINT     NOT NULL,          -- 0 = lundi ... 6 = dimanche
    est_weekend    BIT         NOT NULL,
    est_ferie      BIT         NOT NULL CONSTRAINT DF_Cal_Ferie   DEFAULT 0,
    libelle_ferie  NVARCHAR(60) NULL,
    est_ramadan    BIT         NOT NULL CONSTRAINT DF_Cal_Ramadan DEFAULT 0,
    saison         VARCHAR(10) NOT NULL CONSTRAINT CK_Cal_Saison CHECK (saison IN ('Hiver','Printemps','Ete','Automne'))
);

-- Paramètres métier : les seuils ne sont pas codés en dur dans les triggers / procédures
CREATE TABLE ref.Parametre (
    cle          VARCHAR(50)   NOT NULL CONSTRAINT PK_Parametre PRIMARY KEY,
    valeur       DECIMAL(18,4) NOT NULL,
    unite        NVARCHAR(20)  NULL,
    description  NVARCHAR(300) NOT NULL
);

/* =====================================================================================
   2. RESSOURCES EN EAU (hydro) : pluie, montagne, barrages, nappes
   ===================================================================================== */
CREATE TABLE hydro.Station_Meteo (
    id_station  INT IDENTITY(1,1) CONSTRAINT PK_Station PRIMARY KEY,
    nom         NVARCHAR(100) NOT NULL CONSTRAINT UQ_Station_Nom UNIQUE,
    id_region   INT NOT NULL CONSTRAINT FK_Station_Region REFERENCES ref.Region(id_region),
    altitude_m  INT NOT NULL CONSTRAINT DF_Station_Alt DEFAULT 0,
    latitude    DECIMAL(8,5) NULL,
    longitude   DECIMAL(8,5) NULL
);

CREATE TABLE hydro.Pluviometrie (
    id_mesure      BIGINT IDENTITY(1,1) CONSTRAINT PK_Pluviometrie PRIMARY KEY,
    id_station     INT NOT NULL CONSTRAINT FK_Pluie_Station REFERENCES hydro.Station_Meteo(id_station),
    date_mesure    DATE NOT NULL,
    pluie_mm       DECIMAL(6,2) NOT NULL CONSTRAINT CK_Pluie_Positive CHECK (pluie_mm BETWEEN 0 AND 500),
    temperature_c  DECIMAL(4,1) NULL CONSTRAINT CK_Pluie_Temp CHECK (temperature_c BETWEEN -30 AND 60),
    CONSTRAINT UQ_Pluie_Station_Date UNIQUE (id_station, date_mesure)
);

CREATE TABLE hydro.Montagne (
    id_montagne         INT IDENTITY(1,1) CONSTRAINT PK_Montagne PRIMARY KEY,
    nom                 NVARCHAR(100) NOT NULL CONSTRAINT UQ_Montagne_Nom UNIQUE,
    id_region           INT NOT NULL CONSTRAINT FK_Montagne_Region REFERENCES ref.Region(id_region),
    altitude_max_m      INT NOT NULL,
    surface_bassin_km2  DECIMAL(10,2) NOT NULL CONSTRAINT CK_Montagne_Surface CHECK (surface_bassin_km2 > 0)
);

CREATE TABLE hydro.Enneigement (
    id_mesure             BIGINT IDENTITY(1,1) CONSTRAINT PK_Enneigement PRIMARY KEY,
    id_montagne           INT NOT NULL CONSTRAINT FK_Neige_Montagne REFERENCES hydro.Montagne(id_montagne),
    date_mesure           DATE NOT NULL,
    epaisseur_cm          DECIMAL(6,2) NOT NULL CONSTRAINT CK_Neige_Epaisseur CHECK (epaisseur_cm >= 0),
    surface_enneigee_km2  DECIMAL(10,2) NOT NULL CONSTRAINT CK_Neige_Surface CHECK (surface_enneigee_km2 >= 0),
    temperature_c         DECIMAL(4,1) NULL,
    CONSTRAINT UQ_Neige_Montagne_Date UNIQUE (id_montagne, date_mesure)
);

CREATE TABLE hydro.Barrage (
    id_barrage          INT IDENTITY(1,1) CONSTRAINT PK_Barrage PRIMARY KEY,
    nom                 NVARCHAR(100) NOT NULL CONSTRAINT UQ_Barrage_Nom UNIQUE,
    id_region           INT NOT NULL CONSTRAINT FK_Barrage_Region REFERENCES ref.Region(id_region),
    id_montagne         INT NULL CONSTRAINT FK_Barrage_Montagne REFERENCES hydro.Montagne(id_montagne),
    oued                NVARCHAR(60)  NULL,
    annee_mise_service  SMALLINT      NULL,
    capacite_mm3        DECIMAL(10,2) NOT NULL CONSTRAINT CK_Barrage_Capacite CHECK (capacite_mm3 > 0),
    volume_actuel_mm3   DECIMAL(12,4) NOT NULL,
    surface_bassin_km2  DECIMAL(10,2) NOT NULL,
    coef_ruissellement  DECIMAL(4,3) NOT NULL CONSTRAINT DF_Barrage_Coef DEFAULT 0.030,
    seuil_alerte_pct    DECIMAL(5,2) NOT NULL CONSTRAINT DF_Barrage_SeuilA DEFAULT 40,
    seuil_critique_pct  DECIMAL(5,2) NOT NULL CONSTRAINT DF_Barrage_SeuilC DEFAULT 20,
    capacite_initiale_mm3  DECIMAL(10,2) NULL,                 -- à la mise en service (envasement)
    taux_envasement_pct_an DECIMAL(4,2)  NULL CONSTRAINT CK_Barrage_Envasement CHECK (taux_envasement_pct_an BETWEEN 0 AND 5),
    taux_pct AS CAST(volume_actuel_mm3 * 100.0 / capacite_mm3 AS DECIMAL(5,2)),      -- colonne calculée
    CONSTRAINT CK_Barrage_Volume CHECK (volume_actuel_mm3 BETWEEN 0 AND capacite_mm3),
    CONSTRAINT CK_Barrage_Seuils CHECK (seuil_critique_pct < seuil_alerte_pct)
);

CREATE TABLE hydro.Mesure_Barrage (
    id_mesure        BIGINT IDENTITY(1,1) CONSTRAINT PK_Mesure_Barrage PRIMARY KEY,
    id_barrage       INT NOT NULL CONSTRAINT FK_Mesure_Barrage REFERENCES hydro.Barrage(id_barrage),
    date_mesure      DATE NOT NULL,
    volume_mm3       DECIMAL(12,4) NOT NULL,
    apport_mm3       DECIMAL(12,4) NOT NULL CONSTRAINT DF_MB_Apport DEFAULT 0,   -- entrée : pluie + fonte + débit de base
    lacher_mm3       DECIMAL(12,4) NOT NULL CONSTRAINT DF_MB_Lacher DEFAULT 0,   -- sortie vers les zones
    evaporation_mm3  DECIMAL(12,4) NOT NULL CONSTRAINT DF_MB_Evap   DEFAULT 0,
    deversement_mm3  DECIMAL(12,4) NOT NULL CONSTRAINT DF_MB_Dev    DEFAULT 0,   -- trop-plein (crue)
    CONSTRAINT UQ_Mesure_Barrage_Date UNIQUE (id_barrage, date_mesure)
);

-- Eaux souterraines : la "réserve de secours", surexploitée en période de sécheresse
CREATE TABLE hydro.Nappe (
    id_nappe               INT IDENTITY(1,1) CONSTRAINT PK_Nappe PRIMARY KEY,
    nom                    NVARCHAR(100) NOT NULL CONSTRAINT UQ_Nappe_Nom UNIQUE,
    id_region              INT NOT NULL CONSTRAINT FK_Nappe_Region REFERENCES ref.Region(id_region),
    superficie_km2         DECIMAL(10,2) NOT NULL CONSTRAINT CK_Nappe_Surface CHECK (superficie_km2 > 0),
    porosite_efficace      DECIMAL(4,3)  NOT NULL CONSTRAINT CK_Nappe_Porosite CHECK (porosite_efficace BETWEEN 0.001 AND 0.5),
    coef_infiltration      DECIMAL(4,3)  NOT NULL,
    profondeur_actuelle_m  DECIMAL(9,4)  NOT NULL,          -- profondeur du niveau d'eau (plus grand = pire)
    profondeur_critique_m  DECIMAL(7,2)  NOT NULL
);

CREATE TABLE hydro.Mesure_Nappe (
    id_mesure       BIGINT IDENTITY(1,1) CONSTRAINT PK_Mesure_Nappe PRIMARY KEY,
    id_nappe        INT NOT NULL CONSTRAINT FK_MN_Nappe REFERENCES hydro.Nappe(id_nappe),
    date_mesure     DATE NOT NULL,
    profondeur_m    DECIMAL(9,4) NOT NULL,
    prelevement_m3  DECIMAL(14,2) NOT NULL CONSTRAINT CK_MN_Prel CHECK (prelevement_m3 >= 0),
    recharge_m3     DECIMAL(14,2) NOT NULL CONSTRAINT CK_MN_Rech CHECK (recharge_m3 >= 0),
    CONSTRAINT UQ_Mesure_Nappe_Date UNIQUE (id_nappe, date_mesure)
);

/* =====================================================================================
   3. DISTRIBUTION (distrib) : zones, réseau, ouvrages, abonnés, facturation
   ===================================================================================== */
-- Table TEMPORELLE : chaque changement de quota (rationnement) est historisé automatiquement
CREATE TABLE distrib.Zone_Consommation (
    id_zone             INT IDENTITY(1,1) CONSTRAINT PK_Zone PRIMARY KEY,
    nom                 NVARCHAR(100) NOT NULL CONSTRAINT UQ_Zone_Nom UNIQUE,
    id_region           INT NOT NULL CONSTRAINT FK_Zone_Region REFERENCES ref.Region(id_region),
    type_zone           VARCHAR(20) NOT NULL CONSTRAINT CK_Zone_Type CHECK (type_zone IN ('Urbaine','Agricole','Industrielle')),
    population          INT NULL,
    besoin_ref_m3_jour  DECIMAL(12,2) NOT NULL CONSTRAINT CK_Zone_Besoin CHECK (besoin_ref_m3_jour > 0),
    coef_restriction    DECIMAL(3,2) NOT NULL CONSTRAINT DF_Zone_Coef DEFAULT 1.00,
    surface_irriguee_ha    INT          NULL,                  -- zones agricoles : besoins des cultures (FAO-56)
    culture_principale     VARCHAR(20)  NULL,
    efficience_irrigation  DECIMAL(3,2) NULL CONSTRAINT CK_Zone_Efficience CHECK (efficience_irrigation BETWEEN 0.3 AND 1),
    valide_depuis       DATETIME2(0) GENERATED ALWAYS AS ROW START HIDDEN NOT NULL,
    valide_jusqua       DATETIME2(0) GENERATED ALWAYS AS ROW END   HIDDEN NOT NULL,
    PERIOD FOR SYSTEM_TIME (valide_depuis, valide_jusqua),
    CONSTRAINT CK_Zone_Coef CHECK (coef_restriction BETWEEN 0 AND 1)
) WITH (SYSTEM_VERSIONING = ON (HISTORY_TABLE = distrib.Zone_Consommation_Historique));

CREATE TABLE distrib.Barrage_Zone (
    id_barrage  INT NOT NULL CONSTRAINT FK_BZ_Barrage REFERENCES hydro.Barrage(id_barrage),
    id_zone     INT NOT NULL CONSTRAINT FK_BZ_Zone REFERENCES distrib.Zone_Consommation(id_zone),
    part_pct    DECIMAL(5,2) NOT NULL CONSTRAINT CK_BZ_Part CHECK (part_pct > 0 AND part_pct <= 100),
    CONSTRAINT PK_Barrage_Zone PRIMARY KEY (id_barrage, id_zone)
);

CREATE TABLE distrib.Nappe_Zone (            -- pompage complémentaire dans la nappe
    id_nappe  INT NOT NULL CONSTRAINT FK_NZ_Nappe REFERENCES hydro.Nappe(id_nappe),
    id_zone   INT NOT NULL CONSTRAINT FK_NZ_Zone REFERENCES distrib.Zone_Consommation(id_zone),
    part_pct  DECIMAL(5,2) NOT NULL CONSTRAINT CK_NZ_Part CHECK (part_pct > 0 AND part_pct <= 100),
    CONSTRAINT PK_Nappe_Zone PRIMARY KEY (id_nappe, id_zone)
);

CREATE TABLE distrib.Consommation_Quotidienne (
    id_conso    BIGINT IDENTITY(1,1) CONSTRAINT PK_Conso PRIMARY KEY,
    id_zone     INT NOT NULL CONSTRAINT FK_Conso_Zone REFERENCES distrib.Zone_Consommation(id_zone),
    date_conso  DATE NOT NULL,
    volume_m3   DECIMAL(14,2) NOT NULL CONSTRAINT CK_Conso_Volume CHECK (volume_m3 >= 0),
    CONSTRAINT UQ_Conso_Zone_Date UNIQUE (id_zone, date_conso)
);

-- Secteurs de distribution (DMA) : unité de base de la recherche de fuites
CREATE TABLE distrib.Secteur_Reseau (
    id_secteur          INT IDENTITY(1,1) CONSTRAINT PK_Secteur PRIMARY KEY,
    code                VARCHAR(12)   NOT NULL CONSTRAINT UQ_Secteur_Code UNIQUE,
    nom                 NVARCHAR(100) NOT NULL,
    id_zone             INT NOT NULL CONSTRAINT FK_Secteur_Zone REFERENCES distrib.Zone_Consommation(id_zone),
    part_zone_pct       DECIMAL(5,2)  NOT NULL CONSTRAINT CK_Secteur_Part CHECK (part_zone_pct > 0 AND part_zone_pct <= 100),
    longueur_reseau_km  DECIMAL(8,1)  NOT NULL,
    taux_pertes_base    DECIMAL(4,3)  NOT NULL CONSTRAINT CK_Secteur_Pertes CHECK (taux_pertes_base BETWEEN 0 AND 0.6),
    mnf_ref_m3h         DECIMAL(8,2)  NOT NULL,          -- débit minimum nocturne de référence (sans fuite)
    pression_ref_bar    DECIMAL(4,2)  NOT NULL CONSTRAINT DF_Secteur_Pression DEFAULT 3.0,
    nb_branchements     INT           NULL CONSTRAINT CK_Secteur_Branch CHECK (nb_branchements > 0)   -- Nc de la formule IWA (UARL)
);

CREATE TABLE distrib.Mesure_Secteur (
    id_mesure                BIGINT IDENTITY(1,1) CONSTRAINT PK_Mesure_Secteur PRIMARY KEY,
    id_secteur               INT NOT NULL CONSTRAINT FK_MS_Secteur REFERENCES distrib.Secteur_Reseau(id_secteur),
    date_mesure              DATE NOT NULL,
    volume_injecte_m3        DECIMAL(14,2) NOT NULL CONSTRAINT CK_MS_Inj CHECK (volume_injecte_m3 >= 0),
    volume_facture_m3        DECIMAL(14,2) NOT NULL CONSTRAINT CK_MS_Fact CHECK (volume_facture_m3 >= 0),
    debit_nocturne_min_m3h   DECIMAL(8,2)  NOT NULL,
    pression_moy_bar         DECIMAL(4,2)  NOT NULL,
    volume_non_facture_m3 AS (volume_injecte_m3 - volume_facture_m3),
    CONSTRAINT UQ_Mesure_Secteur_Date UNIQUE (id_secteur, date_mesure)
);

-- Fuites confirmées sur le terrain (vérité terrain pour évaluer le détecteur d'anomalies)
CREATE TABLE distrib.Evenement_Fuite (
    id_fuite      INT IDENTITY(1,1) CONSTRAINT PK_Fuite PRIMARY KEY,
    id_secteur    INT NOT NULL CONSTRAINT FK_Fuite_Secteur REFERENCES distrib.Secteur_Reseau(id_secteur),
    date_debut    DATE NOT NULL,
    date_fin      DATE NOT NULL,
    debit_m3h     DECIMAL(8,2) NOT NULL CONSTRAINT CK_Fuite_Debit CHECK (debit_m3h > 0),
    origine       VARCHAR(12) NOT NULL CONSTRAINT DF_Fuite_Origine DEFAULT 'TERRAIN'
                  CONSTRAINT CK_Fuite_Origine CHECK (origine IN ('TERRAIN','SIMULATION')),
    CONSTRAINT CK_Fuite_Dates CHECK (date_fin >= date_debut)
);

-- Graphe hydraulique : qui alimente qui (requêtes récursives "impact d'une panne")
CREATE TABLE distrib.Ouvrage (
    id_ouvrage           INT IDENTITY(1,1) CONSTRAINT PK_Ouvrage PRIMARY KEY,
    code                 VARCHAR(20)   NOT NULL CONSTRAINT UQ_Ouvrage_Code UNIQUE,
    nom                  NVARCHAR(120) NOT NULL,
    type_ouvrage         VARCHAR(20)   NOT NULL CONSTRAINT CK_Ouvrage_Type CHECK (type_ouvrage IN
                         ('BARRAGE','NAPPE','DESSALEMENT','STATION_TRAITEMENT','RESERVOIR','SECTEUR','PERIMETRE_IRRIGUE','ZONE_INDUSTRIELLE')),
    id_region            INT NOT NULL CONSTRAINT FK_Ouvrage_Region REFERENCES ref.Region(id_region),
    population_desservie INT NULL,
    en_service           BIT NOT NULL CONSTRAINT DF_Ouvrage_Service DEFAULT 1
);

CREATE TABLE distrib.Liaison_Hydraulique (
    id_amont          INT NOT NULL CONSTRAINT FK_Liaison_Amont REFERENCES distrib.Ouvrage(id_ouvrage),
    id_aval           INT NOT NULL CONSTRAINT FK_Liaison_Aval  REFERENCES distrib.Ouvrage(id_ouvrage),
    capacite_m3_jour  DECIMAL(12,2) NULL,
    CONSTRAINT PK_Liaison PRIMARY KEY (id_amont, id_aval),
    CONSTRAINT CK_Liaison_Boucle CHECK (id_amont <> id_aval)
);

-- Tarification progressive par tranches (TEMPORELLE : historique des prix pour l'audit)
CREATE TABLE distrib.Tranche_Tarifaire (
    id_tranche     INT IDENTITY(1,1) CONSTRAINT PK_Tranche PRIMARY KEY,
    type_abonne    VARCHAR(15)  NOT NULL CONSTRAINT CK_Tranche_Type CHECK (type_abonne IN ('Domestique','Commercial','Administration')),
    borne_inf_m3   DECIMAL(8,2) NOT NULL,
    borne_sup_m3   DECIMAL(8,2) NULL,              -- NULL = sans limite
    prix_m3_dh     DECIMAL(6,2) NOT NULL CONSTRAINT CK_Tranche_Prix CHECK (prix_m3_dh >= 0),
    libelle        NVARCHAR(50) NOT NULL,
    valide_depuis  DATETIME2(0) GENERATED ALWAYS AS ROW START HIDDEN NOT NULL,
    valide_jusqua  DATETIME2(0) GENERATED ALWAYS AS ROW END   HIDDEN NOT NULL,
    PERIOD FOR SYSTEM_TIME (valide_depuis, valide_jusqua),
    CONSTRAINT CK_Tranche_Bornes CHECK (borne_sup_m3 IS NULL OR borne_sup_m3 > borne_inf_m3),
    CONSTRAINT UQ_Tranche UNIQUE (type_abonne, borne_inf_m3)
) WITH (SYSTEM_VERSIONING = ON (HISTORY_TABLE = distrib.Tranche_Tarifaire_Historique));

-- Données personnelles : DYNAMIC DATA MASKING (masquées pour les utilisateurs sans UNMASK)
CREATE TABLE distrib.Abonne (
    id_abonne        INT IDENTITY(1,1) CONSTRAINT PK_Abonne PRIMARY KEY,
    numero_contrat   CHAR(10)      NOT NULL CONSTRAINT UQ_Abonne_Contrat UNIQUE,
    nom_complet      NVARCHAR(100) MASKED WITH (FUNCTION = 'partial(1,"*****",0)') NOT NULL,
    cin              VARCHAR(10)   MASKED WITH (FUNCTION = 'default()') NOT NULL,
    telephone        VARCHAR(15)   MASKED WITH (FUNCTION = 'partial(2,"XXXXXX",2)') NULL,
    email            VARCHAR(120)  MASKED WITH (FUNCTION = 'email()') NULL,
    id_secteur       INT NOT NULL CONSTRAINT FK_Abonne_Secteur REFERENCES distrib.Secteur_Reseau(id_secteur),
    type_abonne      VARCHAR(15)   NOT NULL CONSTRAINT CK_Abonne_Type CHECK (type_abonne IN ('Domestique','Commercial','Administration')),
    taille_foyer     TINYINT       NULL,
    date_abonnement  DATE          NOT NULL,
    actif            BIT           NOT NULL CONSTRAINT DF_Abonne_Actif DEFAULT 1
);

CREATE TABLE distrib.Facture (
    id_facture     BIGINT IDENTITY(1,1) CONSTRAINT PK_Facture PRIMARY KEY,
    id_abonne      INT NOT NULL CONSTRAINT FK_Facture_Abonne REFERENCES distrib.Abonne(id_abonne),
    periode        DATE NOT NULL CONSTRAINT CK_Facture_Periode CHECK (DAY(periode) = 1),   -- 1er jour du mois
    conso_m3       DECIMAL(8,2)  NOT NULL CONSTRAINT CK_Facture_Conso CHECK (conso_m3 >= 0),
    montant_dh     DECIMAL(10,2) NOT NULL,
    date_emission  DATE NOT NULL,
    statut         VARCHAR(10) NOT NULL CONSTRAINT DF_Facture_Statut DEFAULT 'Emise'
                   CONSTRAINT CK_Facture_Statut CHECK (statut IN ('Emise','Payee','Impayee')),
    CONSTRAINT UQ_Facture_Abonne_Periode UNIQUE (id_abonne, periode)
);

/* =====================================================================================
   4. EAU DE MER (mer)
   ===================================================================================== */
CREATE TABLE mer.Station_Dessalement (
    id_station_dess   INT IDENTITY(1,1) CONSTRAINT PK_Station_Dess PRIMARY KEY,
    nom               NVARCHAR(100) NOT NULL CONSTRAINT UQ_StationDess_Nom UNIQUE,
    id_region         INT NOT NULL CONSTRAINT FK_StationDess_Region REFERENCES ref.Region(id_region),
    technologie       VARCHAR(30) NOT NULL CONSTRAINT DF_StationDess_Techno DEFAULT 'Osmose inverse',
    capacite_m3_jour  DECIMAL(12,2) NOT NULL CONSTRAINT CK_StationDess_Cap CHECK (capacite_m3_jour > 0),
    cout_m3_dh        DECIMAL(6,2) NOT NULL,
    energie_kwh_m3    DECIMAL(5,2) NOT NULL,
    part_renouvelable_pct DECIMAL(5,2) NOT NULL CONSTRAINT DF_StationDess_ENR DEFAULT 0
);

CREATE TABLE mer.Production_Dessalement (
    id_prod          BIGINT IDENTITY(1,1) CONSTRAINT PK_Prod_Dess PRIMARY KEY,
    id_station_dess  INT NOT NULL CONSTRAINT FK_Prod_Station REFERENCES mer.Station_Dessalement(id_station_dess),
    date_prod        DATE NOT NULL,
    volume_m3        DECIMAL(12,2) NOT NULL CONSTRAINT CK_Prod_Volume CHECK (volume_m3 >= 0),
    statut           VARCHAR(12) NOT NULL CONSTRAINT DF_Prod_Statut DEFAULT 'Realisee'
                     CONSTRAINT CK_Prod_Statut CHECK (statut IN ('Realisee','Planifiee')),
    CONSTRAINT UQ_Prod_Station_Date UNIQUE (id_station_dess, date_prod, statut)
);

/* =====================================================================================
   5. QUALITÉ DE L'EAU (qualite)
   ===================================================================================== */
CREATE TABLE qualite.Point_Controle (
    id_point    INT IDENTITY(1,1) CONSTRAINT PK_Point PRIMARY KEY,
    code        VARCHAR(12)   NOT NULL CONSTRAINT UQ_Point_Code UNIQUE,
    nom         NVARCHAR(120) NOT NULL,
    type_point  VARCHAR(20)   NOT NULL CONSTRAINT CK_Point_Type CHECK (type_point IN ('SORTIE_TRAITEMENT','RESERVOIR','RESEAU','DESSALEMENT')),
    id_region   INT NOT NULL CONSTRAINT FK_Point_Region REFERENCES ref.Region(id_region),
    id_secteur  INT NULL CONSTRAINT FK_Point_Secteur REFERENCES distrib.Secteur_Reseau(id_secteur)
);

-- Normes de potabilité (valeurs indicatives inspirées de la NM 03.7.001 et des lignes directrices OMS)
CREATE TABLE qualite.Norme (
    parametre    VARCHAR(30)   NOT NULL CONSTRAINT PK_Norme PRIMARY KEY,
    libelle      NVARCHAR(60)  NOT NULL,
    unite        NVARCHAR(20)  NOT NULL,
    valeur_min   DECIMAL(10,3) NULL,
    valeur_max   DECIMAL(10,3) NULL,
    gravite      VARCHAR(10)   NOT NULL CONSTRAINT CK_Norme_Gravite CHECK (gravite IN ('Attention','Critique')),
    CONSTRAINT CK_Norme_Bornes CHECK (valeur_min IS NOT NULL OR valeur_max IS NOT NULL)
);

CREATE TABLE qualite.Analyse (
    id_analyse          BIGINT IDENTITY(1,1) CONSTRAINT PK_Analyse PRIMARY KEY,
    id_point            INT NOT NULL CONSTRAINT FK_Analyse_Point REFERENCES qualite.Point_Controle(id_point),
    date_prelevement    DATE NOT NULL,
    ph                  DECIMAL(4,2)  NOT NULL CONSTRAINT CK_Analyse_pH CHECK (ph BETWEEN 0 AND 14),
    turbidite_ntu       DECIMAL(7,2)  NOT NULL CONSTRAINT CK_Analyse_Turb CHECK (turbidite_ntu >= 0),
    chlore_mgl          DECIMAL(5,2)  NOT NULL CONSTRAINT CK_Analyse_Chlore CHECK (chlore_mgl >= 0),
    nitrates_mgl        DECIMAL(6,2)  NOT NULL CONSTRAINT CK_Analyse_NO3 CHECK (nitrates_mgl >= 0),
    conductivite_uscm   DECIMAL(7,1)  NOT NULL,
    temperature_c       DECIMAL(4,1)  NOT NULL,
    coliformes_ufc      INT           NULL,             -- résultat de laboratoire (connu 48 h plus tard)
    statut              VARCHAR(16)   NOT NULL CONSTRAINT DF_Analyse_Statut DEFAULT 'EN_ATTENTE_LABO'
                        CONSTRAINT CK_Analyse_Statut CHECK (statut IN ('CONFORME','NON_CONFORME','EN_ATTENTE_LABO')),
    non_conformites     NVARCHAR(200) NULL,
    CONSTRAINT UQ_Analyse_Point_Date UNIQUE (id_point, date_prelevement)
);

/* =====================================================================================
   6. ASSAINISSEMENT (assain) : épuration et réutilisation des eaux usées
   ===================================================================================== */
CREATE TABLE assain.Station_Epuration (
    id_step             INT IDENTITY(1,1) CONSTRAINT PK_STEP PRIMARY KEY,
    nom                 NVARCHAR(100) NOT NULL CONSTRAINT UQ_STEP_Nom UNIQUE,
    id_zone             INT NOT NULL CONSTRAINT FK_STEP_Zone REFERENCES distrib.Zone_Consommation(id_zone),
    capacite_m3_jour    DECIMAL(12,2) NOT NULL CONSTRAINT CK_STEP_Cap CHECK (capacite_m3_jour > 0),
    niveau_traitement   VARCHAR(12) NOT NULL CONSTRAINT CK_STEP_Niveau CHECK (niveau_traitement IN ('Primaire','Secondaire','Tertiaire')),
    usage_reutilisation NVARCHAR(100) NULL
);

CREATE TABLE assain.Traitement_STEP (
    id_traitement        BIGINT IDENTITY(1,1) CONSTRAINT PK_Traitement PRIMARY KEY,
    id_step              INT NOT NULL CONSTRAINT FK_Traitement_STEP REFERENCES assain.Station_Epuration(id_step),
    date_traitement      DATE NOT NULL,
    volume_entrant_m3    DECIMAL(12,2) NOT NULL,
    volume_traite_m3     DECIMAL(12,2) NOT NULL,
    volume_reutilise_m3  DECIMAL(12,2) NOT NULL,
    dbo5_sortie_mgl      DECIMAL(6,2)  NOT NULL,
    CONSTRAINT CK_Traitement_Volumes CHECK (volume_traite_m3 <= volume_entrant_m3 AND volume_reutilise_m3 <= volume_traite_m3),
    CONSTRAINT UQ_Traitement UNIQUE (id_step, date_traitement)
);

/* =====================================================================================
   7. PILOTAGE (pilotage) : allocations, alertes, interventions, KPI, scénarios
   ===================================================================================== */
CREATE TABLE pilotage.Allocation_Eau (
    id_allocation    BIGINT IDENTITY(1,1) CONSTRAINT PK_Allocation PRIMARY KEY,
    id_barrage       INT NOT NULL CONSTRAINT FK_Alloc_Barrage REFERENCES hydro.Barrage(id_barrage),
    id_zone          INT NOT NULL CONSTRAINT FK_Alloc_Zone REFERENCES distrib.Zone_Consommation(id_zone),
    date_allocation  DATE NOT NULL,
    volume_m3        DECIMAL(14,2) NOT NULL CONSTRAINT CK_Alloc_Volume CHECK (volume_m3 > 0),
    date_saisie      DATETIME2(0) NOT NULL CONSTRAINT DF_Alloc_Saisie DEFAULT SYSDATETIME(),
    saisi_par        NVARCHAR(128) NOT NULL CONSTRAINT DF_Alloc_User DEFAULT ORIGINAL_LOGIN()
);

CREATE TABLE pilotage.Alerte (
    id_alerte       BIGINT IDENTITY(1,1) CONSTRAINT PK_Alerte PRIMARY KEY,
    date_alerte     DATETIME2(0) NOT NULL CONSTRAINT DF_Alerte_Date DEFAULT SYSDATETIME(),
    date_concernee  DATE NOT NULL,
    categorie       VARCHAR(30) NOT NULL CONSTRAINT CK_Alerte_Categorie CHECK (categorie IN
                    ('SECHERESSE','NIVEAU_BAS','NIVEAU_CRITIQUE','AUTONOMIE_FAIBLE','CRUE','DEVERSEMENT',
                     'SURCONSOMMATION','RATIONNEMENT','NAPPE_SUREXPLOITEE','QUALITE','FUITE_SUSPECTEE',
                     'RENDEMENT_FAIBLE','STEP_SATURATION','DONNEES_MANQUANTES','COURBE_GESTION','COMPTEUR_SUSPECT','DERIVE_MODELE')),
    niveau          VARCHAR(10) NOT NULL CONSTRAINT CK_Alerte_Niveau CHECK (niveau IN ('Info','Attention','Critique')),
    id_region       INT NULL CONSTRAINT FK_Alerte_Region  REFERENCES ref.Region(id_region),
    id_barrage      INT NULL CONSTRAINT FK_Alerte_Barrage REFERENCES hydro.Barrage(id_barrage),
    id_zone         INT NULL CONSTRAINT FK_Alerte_Zone    REFERENCES distrib.Zone_Consommation(id_zone),
    id_secteur      INT NULL CONSTRAINT FK_Alerte_Secteur REFERENCES distrib.Secteur_Reseau(id_secteur),
    id_nappe        INT NULL CONSTRAINT FK_Alerte_Nappe   REFERENCES hydro.Nappe(id_nappe),
    id_point        INT NULL CONSTRAINT FK_Alerte_Point   REFERENCES qualite.Point_Controle(id_point),
    message         NVARCHAR(400) NOT NULL,
    traitee         BIT NOT NULL CONSTRAINT DF_Alerte_Traitee DEFAULT 0
);

-- Tickets d'intervention terrain (fuite, qualité, maintenance) : cycle Ouverte -> En_cours -> Cloturee
CREATE TABLE pilotage.Intervention (
    id_intervention       BIGINT IDENTITY(1,1) CONSTRAINT PK_Intervention PRIMARY KEY,
    type_intervention     VARCHAR(12) NOT NULL CONSTRAINT CK_Interv_Type CHECK (type_intervention IN ('FUITE','QUALITE','MAINTENANCE','COMPTEUR')),
    priorite              TINYINT NOT NULL CONSTRAINT CK_Interv_Priorite CHECK (priorite BETWEEN 1 AND 3),   -- 1 = urgent
    statut                VARCHAR(10) NOT NULL CONSTRAINT DF_Interv_Statut DEFAULT 'Ouverte'
                          CONSTRAINT CK_Interv_Statut CHECK (statut IN ('Ouverte','En_cours','Cloturee')),
    id_region             INT NOT NULL CONSTRAINT FK_Interv_Region  REFERENCES ref.Region(id_region),
    id_secteur            INT NULL CONSTRAINT FK_Interv_Secteur REFERENCES distrib.Secteur_Reseau(id_secteur),
    id_point              INT NULL CONSTRAINT FK_Interv_Point   REFERENCES qualite.Point_Controle(id_point),
    id_alerte             BIGINT NULL CONSTRAINT FK_Interv_Alerte REFERENCES pilotage.Alerte(id_alerte),
    id_abonne             INT NULL CONSTRAINT FK_Interv_Abonne REFERENCES distrib.Abonne(id_abonne),
    description           NVARCHAR(400) NOT NULL,
    volume_perdu_estime_m3 DECIMAL(12,2) NULL,
    date_ouverture        DATETIME2(0) NOT NULL CONSTRAINT DF_Interv_Ouverture DEFAULT SYSDATETIME(),
    date_cloture          DATETIME2(0) NULL,
    rapport_cloture       NVARCHAR(400) NULL,
    CONSTRAINT CK_Interv_Cloture CHECK ((statut = 'Cloturee' AND date_cloture IS NOT NULL)
                                     OR (statut <> 'Cloturee' AND date_cloture IS NULL))
);

CREATE TABLE pilotage.KPI_Journalier (
    id_kpi      BIGINT IDENTITY(1,1) CONSTRAINT PK_KPI PRIMARY KEY,
    date_kpi    DATE NOT NULL,
    code_kpi    VARCHAR(40) NOT NULL,
    perimetre   VARCHAR(10) NOT NULL,                     -- 'NATIONAL' ou code région
    valeur      DECIMAL(18,4) NULL,
    unite       NVARCHAR(20) NULL,
    CONSTRAINT UQ_KPI UNIQUE (date_kpi, code_kpi, perimetre)
);

CREATE TABLE pilotage.Scenario (
    id_scenario     INT IDENTITY(1,1) CONSTRAINT PK_Scenario PRIMARY KEY,
    nom             NVARCHAR(100) NOT NULL,
    parametres      NVARCHAR(1000) NOT NULL CONSTRAINT CK_Scenario_JSON CHECK (ISJSON(parametres) = 1),
    date_execution  DATETIME2(0) NOT NULL CONSTRAINT DF_Scenario_Date DEFAULT SYSDATETIME(),
    duree_ms        INT NULL,
    execute_par     NVARCHAR(128) NOT NULL CONSTRAINT DF_Scenario_User DEFAULT ORIGINAL_LOGIN()
);

-- Risque de sécheresse par Monte-Carlo : N tirages aléatoires de la météo future
CREATE TABLE pilotage.Scenario_MonteCarlo (
    id_scenario             INT NOT NULL CONSTRAINT FK_SMC_Scenario REFERENCES pilotage.Scenario(id_scenario) ON DELETE CASCADE,
    id_barrage              INT NOT NULL CONSTRAINT FK_SMC_Barrage REFERENCES hydro.Barrage(id_barrage),
    nb_tirages              INT NOT NULL,
    prob_sous_critique_pct  DECIMAL(5,1) NOT NULL,
    taux_final_p10          DECIMAL(5,2) NOT NULL,
    taux_final_p50          DECIMAL(5,2) NOT NULL,
    taux_final_p90          DECIMAL(5,2) NOT NULL,
    jours_critiques_moyens  DECIMAL(7,1) NOT NULL,
    CONSTRAINT PK_Scenario_MonteCarlo PRIMARY KEY (id_scenario, id_barrage)
);

-- Équipes terrain et tournées du jour
CREATE TABLE pilotage.Equipe (
    id_equipe    INT IDENTITY(1,1) CONSTRAINT PK_Equipe PRIMARY KEY,
    nom          NVARCHAR(60) NOT NULL CONSTRAINT UQ_Equipe_Nom UNIQUE,
    id_region    INT NOT NULL CONSTRAINT FK_Equipe_Region REFERENCES ref.Region(id_region),
    heures_jour  DECIMAL(4,1) NOT NULL CONSTRAINT CK_Equipe_Heures CHECK (heures_jour BETWEEN 1 AND 24)
);

CREATE TABLE pilotage.Affectation (
    id_affectation   BIGINT IDENTITY(1,1) CONSTRAINT PK_Affectation PRIMARY KEY,
    date_affectation DATE NOT NULL,
    id_intervention  BIGINT NOT NULL CONSTRAINT FK_Aff_Interv REFERENCES pilotage.Intervention(id_intervention),
    id_equipe        INT NOT NULL CONSTRAINT FK_Aff_Equipe REFERENCES pilotage.Equipe(id_equipe),
    ordre_passage    INT NOT NULL,
    heures           DECIMAL(4,1) NOT NULL,
    valeur_dh        DECIMAL(12,2) NOT NULL,
    CONSTRAINT UQ_Affectation UNIQUE (date_affectation, id_intervention)
);

-- Coefficients culturaux mensuels (Kc, méthode FAO-56)
CREATE TABLE ref.Coefficient_Cultural (
    culture  VARCHAR(20) NOT NULL,
    mois     TINYINT NOT NULL CONSTRAINT CK_Kc_Mois CHECK (mois BETWEEN 1 AND 12),
    kc       DECIMAL(4,2) NOT NULL CONSTRAINT CK_Kc CHECK (kc BETWEEN 0 AND 1.5),
    CONSTRAINT PK_Coefficient_Cultural PRIMARY KEY (culture, mois)
);

CREATE TABLE pilotage.Scenario_Resultat (
    id_scenario          INT NOT NULL CONSTRAINT FK_ScRes_Scenario REFERENCES pilotage.Scenario(id_scenario) ON DELETE CASCADE,
    id_barrage           INT NOT NULL CONSTRAINT FK_ScRes_Barrage REFERENCES hydro.Barrage(id_barrage),
    volume_initial_mm3   DECIMAL(12,2) NOT NULL,
    volume_final_mm3     DECIMAL(12,2) NOT NULL,
    taux_final_pct       DECIMAL(5,2)  NOT NULL,
    taux_min_pct         DECIMAL(5,2)  NOT NULL,
    jours_sous_critique  INT NOT NULL,
    date_seuil_critique  DATE NULL,
    CONSTRAINT PK_Scenario_Resultat PRIMARY KEY (id_scenario, id_barrage)
);

/* =====================================================================================
   8. INTELLIGENCE ARTIFICIELLE (ia) : registre des modèles, entraînements, prévisions
   ===================================================================================== */
CREATE TABLE ia.Modele (
    id_modele     INT IDENTITY(1,1) CONSTRAINT PK_Modele PRIMARY KEY,
    code          VARCHAR(30)   NOT NULL CONSTRAINT UQ_Modele_Code UNIQUE,
    tache         NVARCHAR(100) NOT NULL,
    architecture  NVARCHAR(200) NOT NULL,
    type_probleme VARCHAR(20)   NOT NULL CONSTRAINT CK_Modele_Type CHECK (type_probleme IN ('REGRESSION','CLASSIFICATION','ANOMALIE'))
);

CREATE TABLE ia.Entrainement (
    id_entrainement    INT IDENTITY(1,1) CONSTRAINT PK_Entrainement PRIMARY KEY,
    id_modele          INT NOT NULL CONSTRAINT FK_Entr_Modele REFERENCES ia.Modele(id_modele),
    date_entrainement  DATETIME2(0) NOT NULL CONSTRAINT DF_Entr_Date DEFAULT SYSDATETIME(),
    duree_s            DECIMAL(8,1) NOT NULL,
    nb_epoques         INT NULL,
    nb_app             INT NOT NULL,
    nb_test            INT NOT NULL,
    hyperparametres    NVARCHAR(MAX) NOT NULL CONSTRAINT CK_Entr_HP  CHECK (ISJSON(hyperparametres) = 1),
    metriques          NVARCHAR(MAX) NOT NULL CONSTRAINT CK_Entr_Met CHECK (ISJSON(metriques) = 1),
    fichier_modele     NVARCHAR(260) NULL,
    en_production      BIT NOT NULL CONSTRAINT DF_Entr_Prod DEFAULT 0
);

CREATE TABLE ia.Prevision (
    id_prevision     BIGINT IDENTITY(1,1) CONSTRAINT PK_Prevision PRIMARY KEY,
    type_prevision   VARCHAR(20) NOT NULL CONSTRAINT CK_Prev_Type CHECK (type_prevision IN ('CONSOMMATION','CONSO_7J','APPORT_BARRAGE','RISQUE_QUALITE')),
    id_objet         INT NOT NULL,                 -- id_zone | id_barrage | id_point
    date_cible       DATE NOT NULL,
    valeur           DECIMAL(16,4) NOT NULL,       -- m³ | Mm³ | probabilité (0-1)
    borne_basse      DECIMAL(16,4) NULL,           -- intervalle de prévision
    borne_haute      DECIMAL(16,4) NULL,
    id_entrainement  INT NOT NULL CONSTRAINT FK_Prev_Entr REFERENCES ia.Entrainement(id_entrainement),
    date_generation  DATETIME2(0) NOT NULL CONSTRAINT DF_Prev_Date DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_Prevision UNIQUE (type_prevision, id_objet, date_cible, id_entrainement)
);

CREATE TABLE ia.Score_Anomalie (
    id_score         BIGINT IDENTITY(1,1) CONSTRAINT PK_Score PRIMARY KEY,
    id_secteur       INT NOT NULL CONSTRAINT FK_Score_Secteur REFERENCES distrib.Secteur_Reseau(id_secteur),
    date_mesure      DATE NOT NULL,
    score            DECIMAL(12,6) NOT NULL,       -- écart au comportement normal (résidus standardisés)
    seuil            DECIMAL(12,6) NOT NULL,
    est_anomalie     AS CAST(CASE WHEN score > seuil THEN 1 ELSE 0 END AS BIT),
    id_entrainement  INT NOT NULL CONSTRAINT FK_Score_Entr REFERENCES ia.Entrainement(id_entrainement),
    traite           BIT NOT NULL CONSTRAINT DF_Score_Traite DEFAULT 0,
    CONSTRAINT UQ_Score UNIQUE (id_secteur, date_mesure, id_entrainement)
);

/* =====================================================================================
   9. AUDIT ET SÉCURITÉ
   ===================================================================================== */
CREATE TABLE audit.Journal_Operation (
    id_journal   BIGINT IDENTITY(1,1) CONSTRAINT PK_Journal PRIMARY KEY,
    date_op      DATETIME2(0) NOT NULL CONSTRAINT DF_Journal_Date DEFAULT SYSDATETIME(),
    utilisateur  NVARCHAR(128) NOT NULL CONSTRAINT DF_Journal_User DEFAULT ORIGINAL_LOGIN(),
    operation    VARCHAR(50) NOT NULL,
    details      NVARCHAR(500) NULL
);

CREATE TABLE audit.Journal_Erreur (
    id_erreur    BIGINT IDENTITY(1,1) CONSTRAINT PK_Erreur PRIMARY KEY,
    date_erreur  DATETIME2(3) NOT NULL CONSTRAINT DF_Erreur_Date DEFAULT SYSDATETIME(),
    utilisateur  NVARCHAR(128) NOT NULL CONSTRAINT DF_Erreur_User DEFAULT ORIGINAL_LOGIN(),
    objet        NVARCHAR(128) NULL,
    numero       INT NULL,
    severite     INT NULL,
    ligne        INT NULL,
    message      NVARCHAR(4000) NULL,
    contexte     NVARCHAR(400) NULL
);

CREATE TABLE audit.Execution_Traitement (
    id_execution  BIGINT IDENTITY(1,1) CONSTRAINT PK_Execution PRIMARY KEY,
    id_lot        UNIQUEIDENTIFIER NOT NULL,
    etape         NVARCHAR(100) NOT NULL,
    debut         DATETIME2(3) NOT NULL,
    fin           DATETIME2(3) NULL,
    duree_ms AS DATEDIFF(MILLISECOND, debut, fin),
    statut        VARCHAR(10) NOT NULL CONSTRAINT CK_Exec_Statut CHECK (statut IN ('EN_COURS','SUCCES','ECHEC')),
    message       NVARCHAR(1000) NULL
);

CREATE TABLE audit.Journal_DDL (
    id_ddl       BIGINT IDENTITY(1,1) CONSTRAINT PK_Journal_DDL PRIMARY KEY,
    date_ddl     DATETIME2(0) NOT NULL CONSTRAINT DF_DDL_Date DEFAULT SYSDATETIME(),
    utilisateur  NVARCHAR(128) NOT NULL,
    evenement    NVARCHAR(100) NOT NULL,
    objet        NVARCHAR(260) NULL,
    commande     NVARCHAR(MAX) NULL
);

CREATE TABLE secu.Utilisateur_Region (       -- périmètre géographique de chaque utilisateur (RLS)
    nom_utilisateur  SYSNAME NOT NULL,
    id_region        INT NOT NULL CONSTRAINT FK_UR_Region REFERENCES ref.Region(id_region),
    CONSTRAINT PK_Utilisateur_Region PRIMARY KEY (nom_utilisateur, id_region)
);
GO

/* =====================================================================================
   9 bis. MODULES AVANCÉS (version 2.1) : gestion des barrages, transferts, compteurs
   ===================================================================================== */
-- Courbe de gestion : remplissage minimal visé chaque mois (on remplit en hiver pour passer l'été)
CREATE TABLE hydro.Courbe_Gestion (
    id_barrage        INT NOT NULL CONSTRAINT FK_CG_Barrage REFERENCES hydro.Barrage(id_barrage),
    mois              TINYINT NOT NULL CONSTRAINT CK_CG_Mois CHECK (mois BETWEEN 1 AND 12),
    taux_cible_pct    DECIMAL(5,2) NOT NULL CONSTRAINT CK_CG_Taux CHECK (taux_cible_pct BETWEEN 0 AND 100),
    CONSTRAINT PK_Courbe_Gestion PRIMARY KEY (id_barrage, mois)
);

-- Transferts inter-bassins possibles (inspiré de l'« autoroute de l'eau » Sebou -> Bouregreg)
CREATE TABLE hydro.Liaison_Transfert (
    id_liaison          INT IDENTITY(1,1) CONSTRAINT PK_Liaison_Transfert PRIMARY KEY,
    id_barrage_source   INT NOT NULL CONSTRAINT FK_LT_Source REFERENCES hydro.Barrage(id_barrage),
    id_barrage_cible    INT NOT NULL CONSTRAINT FK_LT_Cible  REFERENCES hydro.Barrage(id_barrage),
    capacite_mm3_jour   DECIMAL(8,4) NOT NULL CONSTRAINT CK_LT_Cap CHECK (capacite_mm3_jour > 0),
    energie_kwh_m3      DECIMAL(5,3) NOT NULL,               -- pompage
    libelle             NVARCHAR(150) NOT NULL,
    CONSTRAINT CK_LT_Boucle CHECK (id_barrage_source <> id_barrage_cible),
    CONSTRAINT UQ_LT UNIQUE (id_barrage_source, id_barrage_cible)
);

CREATE TABLE pilotage.Plan_Transfert (
    id_plan            BIGINT IDENTITY(1,1) CONSTRAINT PK_Plan_Transfert PRIMARY KEY,
    date_plan          DATE NOT NULL,
    id_liaison         INT NOT NULL CONSTRAINT FK_PT_Liaison REFERENCES hydro.Liaison_Transfert(id_liaison),
    volume_mm3         DECIMAL(10,4) NOT NULL CONSTRAINT CK_PT_Volume CHECK (volume_mm3 > 0),
    nb_jours           INT NOT NULL,
    energie_mwh        DECIMAL(12,2) NOT NULL,
    statut             VARCHAR(10) NOT NULL CONSTRAINT DF_PT_Statut DEFAULT 'Propose'
                       CONSTRAINT CK_PT_Statut CHECK (statut IN ('Propose','Execute')),
    justification      NVARCHAR(400) NOT NULL
);

-- Anomalies de compteur réelles (VÉRITÉ TERRAIN pour évaluer le détecteur ; jamais vue par l'IA)
CREATE TABLE distrib.Anomalie_Compteur (
    id_anomalie     INT IDENTITY(1,1) CONSTRAINT PK_Anomalie_Compteur PRIMARY KEY,
    id_abonne       INT NOT NULL CONSTRAINT FK_AC_Abonne REFERENCES distrib.Abonne(id_abonne),
    type_anomalie   VARCHAR(25) NOT NULL CONSTRAINT CK_AC_Type CHECK (type_anomalie IN ('COMPTEUR_BLOQUE','FUITE_APRES_COMPTEUR','FRAUDE')),
    debut           DATE NOT NULL CONSTRAINT CK_AC_Debut CHECK (DAY(debut) = 1),
    CONSTRAINT UQ_AC_Abonne UNIQUE (id_abonne)
);

-- Scores de l'autoencodeur sur les profils mensuels des abonnés
CREATE TABLE ia.Score_Abonne (
    id_score          BIGINT IDENTITY(1,1) CONSTRAINT PK_Score_Abonne PRIMARY KEY,
    id_abonne         INT NOT NULL CONSTRAINT FK_SA_Abonne REFERENCES distrib.Abonne(id_abonne),
    score             DECIMAL(12,6) NOT NULL,
    seuil             DECIMAL(12,6) NOT NULL,
    est_suspect       AS CAST(CASE WHEN score > seuil THEN 1 ELSE 0 END AS BIT),
    segment           TINYINT NULL,                       -- typologie de consommation (k-means sur l'espace latent)
    anomalie_probable VARCHAR(25) NULL,                    -- interprétation de la forme de l'écart
    perte_estimee_dh  DECIMAL(10,2) NULL,                  -- manque à gagner annuel estimé
    id_entrainement   INT NOT NULL CONSTRAINT FK_SA_Entr REFERENCES ia.Entrainement(id_entrainement),
    CONSTRAINT UQ_Score_Abonne UNIQUE (id_abonne, id_entrainement)
);
GO

/* =====================================================================================
   10. INDEX (requêtes par date, tableau de bord, analytique)
   ===================================================================================== */
CREATE INDEX IX_Pluie_Date         ON hydro.Pluviometrie (date_mesure) INCLUDE (id_station, pluie_mm, temperature_c);
CREATE INDEX IX_MesureB_Date       ON hydro.Mesure_Barrage (id_barrage, date_mesure DESC) INCLUDE (volume_mm3, apport_mm3, lacher_mm3, evaporation_mm3);
CREATE INDEX IX_Conso_Date         ON distrib.Consommation_Quotidienne (date_conso) INCLUDE (id_zone, volume_m3);
CREATE INDEX IX_MesureS_Date       ON distrib.Mesure_Secteur (date_mesure) INCLUDE (id_secteur, volume_injecte_m3, volume_facture_m3, debit_nocturne_min_m3h);
CREATE INDEX IX_Analyse_Date       ON qualite.Analyse (date_prelevement) INCLUDE (id_point, statut);
CREATE INDEX IX_Alerte_NonTraitee  ON pilotage.Alerte (categorie, date_concernee) INCLUDE (niveau, id_region) WHERE traitee = 0;      -- index filtré
CREATE INDEX IX_Interv_Ouvertes    ON pilotage.Intervention (statut, priorite) WHERE statut <> 'Cloturee';                           -- index filtré
CREATE INDEX IX_Prevision_Cible    ON ia.Prevision (type_prevision, id_objet, date_cible) INCLUDE (valeur, date_generation);
CREATE INDEX IX_Abonne_Secteur     ON distrib.Abonne (id_secteur) INCLUDE (type_abonne, actif);
-- Index COLUMNSTORE : agrégations rapides sur la facturation (millions de lignes en production)
-- Index ajoutés suite aux suggestions de l'optimiseur (audit.sp_RapportPerformance, index manquants)
CREATE INDEX IX_Score_Entrainement ON ia.Score_Anomalie (id_entrainement, date_mesure) INCLUDE (id_secteur, score, seuil, traite);
CREATE INDEX IX_Facture_Periode    ON distrib.Facture (periode) INCLUDE (id_abonne, conso_m3, montant_dh, statut);
CREATE NONCLUSTERED COLUMNSTORE INDEX NCCI_Facture ON distrib.Facture (periode, id_abonne, conso_m3, montant_dh, statut);
GO
PRINT N'01 — Tables, contraintes et index créés.';
GO

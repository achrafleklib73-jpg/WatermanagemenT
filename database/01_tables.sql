/* =====================================================================================
   SIGIE-Q — Fichier 01 : tables, contraintes et index
   5.1 surveillance de la qualité et traçabilité des pollutions : ref, terrain, mesure
   5.2 captage, traitement et production d'eau potable          : traitement, reseau
   Décision et intelligence artificielle                         : pilotage, ia, audit, secu
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE QualiteEau;
GO

/* =====================================================================================
   1. RÉFÉRENTIELS
   ===================================================================================== */
CREATE TABLE ref.Parametre (                       -- paramètres de configuration (seuils, vitesses, coûts)
    code         VARCHAR(40)   NOT NULL CONSTRAINT PK_Parametre PRIMARY KEY,
    valeur       FLOAT         NOT NULL,
    unite        NVARCHAR(30)  NULL,
    description  NVARCHAR(300) NOT NULL
);

CREATE TABLE ref.Calendrier (
    date_jour              DATE        NOT NULL CONSTRAINT PK_Calendrier PRIMARY KEY,
    annee                  SMALLINT    NOT NULL,
    mois                   TINYINT     NOT NULL,
    jour_annee             SMALLINT    NOT NULL,
    jour_semaine           TINYINT     NOT NULL,            -- 1 = lundi
    saison                 VARCHAR(10) NOT NULL CONSTRAINT CK_Cal_Saison CHECK (saison IN ('HIVER','PRINTEMPS','ETE','AUTOMNE')),
    campagne_sucriere      BIT         NOT NULL,            -- activité saisonnière d'une source industrielle
    periode_fertilisation  BIT         NOT NULL             -- apports d'engrais : risque de lessivage des nitrates
);

CREATE TABLE ref.Classe_Qualite (                  -- grille de qualité des eaux de surface (5 classes)
    classe   TINYINT      NOT NULL CONSTRAINT PK_Classe PRIMARY KEY CONSTRAINT CK_Classe CHECK (classe BETWEEN 1 AND 5),
    libelle  NVARCHAR(20) NOT NULL,
    couleur  CHAR(7)      NOT NULL
);

CREATE TABLE ref.Parametre_Qualite (
    id_parametre           INT IDENTITY(1,1) CONSTRAINT PK_Parametre_Qualite PRIMARY KEY,
    code                   VARCHAR(12)  NOT NULL CONSTRAINT UQ_ParamQ_Code UNIQUE,
    nom                    NVARCHAR(80) NOT NULL,
    unite                  NVARCHAR(20) NOT NULL,
    famille                VARCHAR(20)  NOT NULL CONSTRAINT CK_ParamQ_Famille CHECK (famille IN
                           ('PHYSICO_CHIMIQUE','NUTRIMENT','METAL','PESTICIDE','EMERGENT','MICROBIOLOGIQUE','BIOLOGIQUE','TRAITEMENT')),
    sens_degradation       CHAR(1)      NOT NULL CONSTRAINT DF_ParamQ_Sens DEFAULT '+'
                           CONSTRAINT CK_ParamQ_Sens CHECK (sens_degradation IN ('+','-')),   -- '-' : plus bas = pire (oxygène)
    mesure_sonde           BIT          NOT NULL CONSTRAINT DF_ParamQ_Sonde DEFAULT 0,
    limite_quantification  FLOAT        NULL
);

/* Normes : table TEMPORELLE — chaque modification de seuil est historisée (ex. ajout de la limite PFAS). */
CREATE TABLE ref.Norme (
    id_norme      INT IDENTITY(1,1) CONSTRAINT PK_Norme PRIMARY KEY,
    id_parametre  INT          NOT NULL CONSTRAINT FK_Norme_Param REFERENCES ref.Parametre_Qualite(id_parametre),
    usage         VARCHAR(12)  NOT NULL CONSTRAINT CK_Norme_Usage CHECK (usage IN ('EAU_POTABLE','EAU_BRUTE')),
    valeur_min    FLOAT        NULL,
    valeur_max    FLOAT        NULL,
    reference     NVARCHAR(150) NOT NULL,
    valide_depuis DATETIME2(7) GENERATED ALWAYS AS ROW START NOT NULL,
    valide_jusqua DATETIME2(7) GENERATED ALWAYS AS ROW END   NOT NULL,
    PERIOD FOR SYSTEM_TIME (valide_depuis, valide_jusqua),
    CONSTRAINT UQ_Norme UNIQUE (id_parametre, usage),
    CONSTRAINT CK_Norme_Bornes CHECK (valeur_min IS NOT NULL OR valeur_max IS NOT NULL)
) WITH (SYSTEM_VERSIONING = ON (HISTORY_TABLE = ref.Norme_Historique));

CREATE TABLE ref.Grille_Qualite (                  -- borne haute de chaque classe (sens '+') ou borne basse (sens '-')
    id_parametre  INT     NOT NULL CONSTRAINT FK_Grille_Param REFERENCES ref.Parametre_Qualite(id_parametre),
    classe        TINYINT NOT NULL CONSTRAINT FK_Grille_Classe REFERENCES ref.Classe_Qualite(classe),
    borne         FLOAT   NOT NULL,
    CONSTRAINT PK_Grille PRIMARY KEY (id_parametre, classe),
    CONSTRAINT CK_Grille_Classe CHECK (classe BETWEEN 1 AND 4)   -- au-delà de la borne de classe 4 : classe 5
);
GO

/* =====================================================================================
   2. TRAITEMENT ET RÉSEAU (créés avant le terrain : les points de surveillance y font référence)
   ===================================================================================== */
CREATE TABLE traitement.Station (
    id_station        INT IDENTITY(1,1) CONSTRAINT PK_Station PRIMARY KEY,
    code              VARCHAR(12)   NOT NULL CONSTRAINT UQ_Station_Code UNIQUE,
    nom               NVARCHAR(100) NOT NULL,
    type_ressource    VARCHAR(12)   NOT NULL CONSTRAINT CK_Station_Ressource CHECK (type_ressource IN ('SURFACE','SOUTERRAINE')),
    capacite_m3j      INT           NOT NULL CONSTRAINT CK_Station_Capacite CHECK (capacite_m3j > 0),
    filiere           NVARCHAR(300) NOT NULL,
    mise_en_service   SMALLINT      NOT NULL
);

CREATE TABLE traitement.Etape_Filiere (
    id_etape    INT IDENTITY(1,1) CONSTRAINT PK_Etape PRIMARY KEY,
    id_station  INT           NOT NULL CONSTRAINT FK_Etape_Station REFERENCES traitement.Station(id_station),
    ordre       TINYINT       NOT NULL,
    nom         NVARCHAR(60)  NOT NULL,
    role        NVARCHAR(250) NOT NULL,
    CONSTRAINT UQ_Etape UNIQUE (id_station, ordre)
);

CREATE TABLE traitement.Reactif (
    id_reactif  INT IDENTITY(1,1) CONSTRAINT PK_Reactif PRIMARY KEY,
    code        VARCHAR(12)   NOT NULL CONSTRAINT UQ_Reactif UNIQUE,
    nom         NVARCHAR(80)  NOT NULL,
    usage       NVARCHAR(150) NOT NULL,
    cout_dh_kg  DECIMAL(8,2)  NOT NULL CONSTRAINT CK_Reactif_Cout CHECK (cout_dh_kg > 0)
);

CREATE TABLE reseau.Reservoir (
    id_reservoir    INT IDENTITY(1,1) CONSTRAINT PK_Reservoir PRIMARY KEY,
    code            VARCHAR(12)   NOT NULL CONSTRAINT UQ_Reservoir UNIQUE,
    nom             NVARCHAR(100) NOT NULL,
    capacite_m3     INT           NOT NULL,
    temps_sejour_h  DECIMAL(5,1)  NOT NULL
);

CREATE TABLE reseau.Alimentation (                 -- quelle station alimente quel réservoir, et dans quelle proportion
    id_station    INT          NOT NULL CONSTRAINT FK_Alim_Station REFERENCES traitement.Station(id_station),
    id_reservoir  INT          NOT NULL CONSTRAINT FK_Alim_Reservoir REFERENCES reseau.Reservoir(id_reservoir),
    part_pct      DECIMAL(5,1) NOT NULL CONSTRAINT CK_Alim_Part CHECK (part_pct > 0 AND part_pct <= 100),
    CONSTRAINT PK_Alimentation PRIMARY KEY (id_station, id_reservoir)
);

CREATE TABLE reseau.Secteur (
    id_secteur    INT IDENTITY(1,1) CONSTRAINT PK_Secteur PRIMARY KEY,
    code          VARCHAR(12)   NOT NULL CONSTRAINT UQ_Secteur UNIQUE,
    nom           NVARCHAR(100) NOT NULL,
    population    INT           NOT NULL,
    id_reservoir  INT           NOT NULL CONSTRAINT FK_Secteur_Reservoir REFERENCES reseau.Reservoir(id_reservoir)
);

CREATE TABLE reseau.Mesure_Reseau (
    id_secteur            INT          NOT NULL CONSTRAINT FK_MesRes_Secteur REFERENCES reseau.Secteur(id_secteur),
    date_mesure           DATE         NOT NULL,
    chlore_residuel_mg_l  DECIMAL(4,2) NOT NULL CONSTRAINT CK_MesRes_Chlore CHECK (chlore_residuel_mg_l >= 0),
    turbidite_ntu         DECIMAL(5,2) NOT NULL,
    plaintes_gout_odeur   SMALLINT     NOT NULL CONSTRAINT DF_MesRes_Plaintes DEFAULT 0,
    CONSTRAINT PK_Mesure_Reseau PRIMARY KEY (id_secteur, date_mesure)
);
GO

/* =====================================================================================
   3. TERRAIN : bassin, masses d'eau, points de surveillance, sources de pollution
   ===================================================================================== */
CREATE TABLE terrain.Bassin (
    id_bassin        INT IDENTITY(1,1) CONSTRAINT PK_Bassin PRIMARY KEY,
    nom              NVARCHAR(100) NOT NULL,
    oued_principal   NVARCHAR(60)  NOT NULL,
    superficie_km2   INT           NOT NULL
);

CREATE TABLE terrain.Masse_Eau (
    id_masse_eau  INT IDENTITY(1,1) CONSTRAINT PK_Masse_Eau PRIMARY KEY,
    id_bassin     INT           NOT NULL CONSTRAINT FK_Masse_Bassin REFERENCES terrain.Bassin(id_bassin),
    code          VARCHAR(12)   NOT NULL CONSTRAINT UQ_Masse_Code UNIQUE,
    nom           NVARCHAR(100) NOT NULL,
    type_masse    VARCHAR(8)    NOT NULL CONSTRAINT CK_Masse_Type CHECK (type_masse IN ('RIVIERE','RETENUE','NAPPE'))
);

CREATE TABLE terrain.Point_Surveillance (
    id_point          INT IDENTITY(1,1) CONSTRAINT PK_Point PRIMARY KEY,
    code              VARCHAR(20)   NOT NULL CONSTRAINT UQ_Point_Code UNIQUE,
    nom               NVARCHAR(100) NOT NULL,
    type_point        VARCHAR(15)   NOT NULL CONSTRAINT CK_Point_Type CHECK (type_point IN
                      ('RIVIERE','RETENUE','CAPTAGE','PIEZOMETRE','SORTIE_STATION','RESEAU')),
    id_masse_eau      INT           NULL CONSTRAINT FK_Point_Masse REFERENCES terrain.Masse_Eau(id_masse_eau),
    pk_km             DECIMAL(6,1)  NULL,              -- point kilométrique le long de l'oued (propagation)
    latitude          DECIMAL(8,5)  NOT NULL,
    longitude         DECIMAL(8,5)  NOT NULL,
    sonde_continue    BIT           NOT NULL CONSTRAINT DF_Point_Sonde DEFAULT 0,
    frequence_labo_j  TINYINT       NOT NULL CONSTRAINT DF_Point_Freq DEFAULT 7,
    id_station        INT           NULL CONSTRAINT FK_Point_Station REFERENCES traitement.Station(id_station),
    id_secteur        INT           NULL CONSTRAINT FK_Point_Secteur REFERENCES reseau.Secteur(id_secteur),
    actif             BIT           NOT NULL CONSTRAINT DF_Point_Actif DEFAULT 1,
    CONSTRAINT CK_Point_Pk CHECK (type_point NOT IN ('RIVIERE','RETENUE','CAPTAGE') OR pk_km IS NOT NULL)
);

CREATE TABLE terrain.Source_Pollution (
    id_source           INT IDENTITY(1,1) CONSTRAINT PK_Source PRIMARY KEY,
    code                VARCHAR(20)   NOT NULL CONSTRAINT UQ_Source_Code UNIQUE,
    nom                 NVARCHAR(100) NOT NULL,
    type_source         VARCHAR(12)   NOT NULL CONSTRAINT CK_Source_Type CHECK (type_source IN ('INDUSTRIELLE','AGRICOLE','DOMESTIQUE')),
    activite            NVARCHAR(120) NOT NULL,
    id_masse_eau        INT           NOT NULL CONSTRAINT FK_Source_Masse REFERENCES terrain.Masse_Eau(id_masse_eau),
    pk_km               DECIMAL(6,1)  NOT NULL,
    latitude            DECIMAL(8,5)  NOT NULL,
    longitude           DECIMAL(8,5)  NOT NULL,
    debit_rejet_m3j     INT           NULL,
    autorisee           BIT           NOT NULL CONSTRAINT DF_Source_Autorisee DEFAULT 1,
    contact_exploitant  NVARCHAR(120) MASKED WITH (FUNCTION = 'email()') NULL
);

/* Empreinte de chaque source : apport de concentration au point de rejet pour une intensité 1.
   Sert à la simulation, au traçage par similarité (T-SQL) et à l'évaluation du réseau de traçage. */
CREATE TABLE terrain.Signature_Source (
    id_source     INT   NOT NULL CONSTRAINT FK_Sig_Source REFERENCES terrain.Source_Pollution(id_source),
    id_parametre  INT   NOT NULL CONSTRAINT FK_Sig_Param REFERENCES ref.Parametre_Qualite(id_parametre),
    apport        FLOAT NOT NULL,                    -- négatif possible (oxygène consommé, pH abaissé)
    CONSTRAINT PK_Signature PRIMARY KEY (id_source, id_parametre)
);

/* Graphe hydraulique : sources -> points -> captage -> station -> réservoir -> secteur (MATCH, SHORTEST_PATH). */
CREATE TABLE terrain.Noeud (
    code        VARCHAR(20)   NOT NULL CONSTRAINT UQ_Noeud_Code UNIQUE,
    nom         NVARCHAR(100) NOT NULL,
    type_noeud  VARCHAR(10)   NOT NULL CONSTRAINT CK_Noeud_Type CHECK (type_noeud IN ('SOURCE','POINT','STATION','RESERVOIR','SECTEUR')),
    id_objet    INT           NOT NULL
) AS NODE;

CREATE TABLE terrain.Ecoulement (
    distance_km      FLOAT NOT NULL,
    temps_transit_h  FLOAT NOT NULL
) AS EDGE;
GO

/* =====================================================================================
   4. MESURES : météo, sondes en continu, laboratoire
   ===================================================================================== */
CREATE TABLE mesure.Meteo (
    date_jour          DATE         NOT NULL CONSTRAINT PK_Meteo PRIMARY KEY,
    pluie_mm           DECIMAL(5,1) NOT NULL CONSTRAINT CK_Meteo_Pluie CHECK (pluie_mm BETWEEN 0 AND 300),
    temperature_air_c  DECIMAL(4,1) NOT NULL,
    ensoleillement_h   DECIMAL(3,1) NOT NULL CONSTRAINT CK_Meteo_Soleil CHECK (ensoleillement_h BETWEEN 0 AND 15)
);

/* Sondes multiparamètres : moyennes journalières. NULL = donnée manquante (panne de transmission). */
CREATE TABLE mesure.Mesure_Sonde (
    id_point            INT          NOT NULL CONSTRAINT FK_Sonde_Point REFERENCES terrain.Point_Surveillance(id_point),
    date_mesure         DATE         NOT NULL,
    temperature_c       DECIMAL(4,1) NULL,
    ph                  DECIMAL(4,2) NULL CONSTRAINT CK_Sonde_Ph CHECK (ph BETWEEN 0 AND 14),
    conductivite_us     DECIMAL(7,1) NULL CONSTRAINT CK_Sonde_Cond CHECK (conductivite_us >= 0),
    turbidite_ntu       DECIMAL(7,2) NULL CONSTRAINT CK_Sonde_Turb CHECK (turbidite_ntu >= 0),
    oxygene_mg_l        DECIMAL(5,2) NULL CONSTRAINT CK_Sonde_O2 CHECK (oxygene_mg_l >= 0),
    nitrates_mg_l       DECIMAL(6,2) NULL CONSTRAINT CK_Sonde_NO3 CHECK (nitrates_mg_l >= 0),
    ammonium_mg_l       DECIMAL(6,3) NULL CONSTRAINT CK_Sonde_NH4 CHECK (ammonium_mg_l >= 0),
    cot_mg_l            DECIMAL(5,2) NULL CONSTRAINT CK_Sonde_COT CHECK (cot_mg_l >= 0),
    chlorophylle_ug_l   DECIMAL(6,1) NULL CONSTRAINT CK_Sonde_Chl CHECK (chlorophylle_ug_l >= 0),
    phycocyanine_ug_l   DECIMAL(6,2) NULL CONSTRAINT CK_Sonde_PC CHECK (phycocyanine_ug_l >= 0),
    statut_donnee       VARCHAR(9)   NOT NULL CONSTRAINT DF_Sonde_Statut DEFAULT 'BRUTE'
                        CONSTRAINT CK_Sonde_Statut CHECK (statut_donnee IN ('BRUTE','VALIDE','SUSPECTE')),
    CONSTRAINT PK_Mesure_Sonde PRIMARY KEY (id_point, date_mesure)
);

CREATE TABLE mesure.Prelevement (
    id_prelevement    INT IDENTITY(1,1) CONSTRAINT PK_Prelevement PRIMARY KEY,
    id_point          INT           NOT NULL CONSTRAINT FK_Prel_Point REFERENCES terrain.Point_Surveillance(id_point),
    date_prelevement  DATE          NOT NULL,
    laboratoire       NVARCHAR(60)  NOT NULL,
    preleveur         NVARCHAR(60)  MASKED WITH (FUNCTION = 'partial(1,"*****",0)') NULL,
    statut            VARCHAR(10)   NOT NULL CONSTRAINT DF_Prel_Statut DEFAULT 'EN_ATTENTE'
                      CONSTRAINT CK_Prel_Statut CHECK (statut IN ('EN_ATTENTE','VALIDE')),
    date_resultat     DATE          NULL,
    CONSTRAINT UQ_Prelevement UNIQUE (id_point, date_prelevement),
    CONSTRAINT CK_Prel_Dates CHECK (date_resultat IS NULL OR date_resultat >= date_prelevement)
);

CREATE TABLE mesure.Resultat_Analyse (
    id_prelevement  INT     NOT NULL CONSTRAINT FK_Res_Prel REFERENCES mesure.Prelevement(id_prelevement),
    id_parametre    INT     NOT NULL CONSTRAINT FK_Res_Param REFERENCES ref.Parametre_Qualite(id_parametre),
    valeur          FLOAT   NOT NULL CONSTRAINT CK_Res_Valeur CHECK (valeur >= -50),
    sous_lq         BIT     NOT NULL CONSTRAINT DF_Res_SousLQ DEFAULT 0,      -- inférieur à la limite de quantification
    est_conforme    BIT     NOT NULL CONSTRAINT DF_Res_Conforme DEFAULT 1,   -- calculé par trigger selon la norme applicable
    classe_qualite  TINYINT NULL,                                            -- 1 à 5 (eaux de surface et souterraines)
    CONSTRAINT PK_Resultat PRIMARY KEY (id_prelevement, id_parametre)
);

/* Vérité terrain : connue PARCE QUE les données sont simulées. Sert uniquement à évaluer
   la détection, le traçage et la prévision de propagation. */
CREATE TABLE mesure.Evenement_Simule (
    id_evenement    INT IDENTITY(1,1) CONSTRAINT PK_Evenement PRIMARY KEY,
    id_source       INT           NOT NULL CONSTRAINT FK_Evt_Source REFERENCES terrain.Source_Pollution(id_source),
    type_evenement  VARCHAR(22)   NOT NULL CONSTRAINT CK_Evt_Type CHECK (type_evenement IN
                    ('DEVERSEMENT_ACCIDENTEL','REJET_ANORMAL','LESSIVAGE_AGRICOLE','DEBORDEMENT_STEP')),
    date_debut      DATE          NOT NULL,
    duree_j         TINYINT       NOT NULL CONSTRAINT CK_Evt_Duree CHECK (duree_j BETWEEN 1 AND 20),
    intensite       FLOAT         NOT NULL CONSTRAINT CK_Evt_Intensite CHECK (intensite > 0),
    description     NVARCHAR(200) NULL
);
GO

/* =====================================================================================
   5. TRAITEMENT : exploitation, équipements, lots, recommandations (5.2)
   ===================================================================================== */
CREATE TABLE traitement.Exploitation (
    id_exploitation         INT IDENTITY(1,1) CONSTRAINT PK_Exploitation PRIMARY KEY,
    id_station              INT          NOT NULL CONSTRAINT FK_Expl_Station REFERENCES traitement.Station(id_station),
    date_exploitation       DATE         NOT NULL,
    volume_produit_m3       INT          NOT NULL CONSTRAINT CK_Expl_Volume CHECK (volume_produit_m3 >= 0),
    -- eau brute
    turbidite_brute         DECIMAL(7,2) NULL,
    ph_brut                 DECIMAL(4,2) NULL,
    temperature_c           DECIMAL(4,1) NULL,
    cot_brut                DECIMAL(5,2) NULL,
    ammonium_brut           DECIMAL(6,3) NULL,
    nitrates_brut           DECIMAL(6,2) NULL,
    phycocyanine_brute      DECIMAL(6,2) NULL,
    pesticides_brut_ug_l    DECIMAL(6,3) NULL,
    -- consignes de traitement
    dose_coagulant_mg_l     DECIMAL(5,1) NOT NULL CONSTRAINT DF_Expl_Coag DEFAULT 0,
    dose_cap_mg_l           DECIMAL(5,1) NOT NULL CONSTRAINT DF_Expl_CAP DEFAULT 0,      -- charbon actif en poudre
    dose_chlore_mg_l        DECIMAL(4,2) NOT NULL,
    taux_denitratation_pct  DECIMAL(5,1) NOT NULL CONSTRAINT DF_Expl_Denit DEFAULT 0,    -- part du débit sur résine
    -- eau produite
    turbidite_traitee       DECIMAL(5,2) NULL,
    cot_traite              DECIMAL(5,2) NULL,
    chlore_residuel_mg_l    DECIMAL(4,2) NULL,
    aluminium_ug_l          DECIMAL(6,1) NULL,
    thm_ug_l                DECIMAL(6,1) NULL,             -- trihalométhanes : sous-produits de la chloration
    nitrates_traite         DECIMAL(6,2) NULL,
    pesticides_traite_ug_l  DECIMAL(6,3) NULL,
    ecoli_traite            SMALLINT     NULL,
    energie_kwh             INT          NOT NULL,
    cout_reactifs_dh        DECIMAL(10,2) NOT NULL,
    mode_pilotage           VARCHAR(9)   NOT NULL CONSTRAINT DF_Expl_Mode DEFAULT 'OPERATEUR'
                            CONSTRAINT CK_Expl_Mode CHECK (mode_pilotage IN ('OPERATEUR','IA','REGLE')),
    CONSTRAINT UQ_Exploitation UNIQUE (id_station, date_exploitation)
);

CREATE TABLE traitement.Equipement (
    id_equipement          INT IDENTITY(1,1) CONSTRAINT PK_Equipement PRIMARY KEY,
    id_station             INT           NOT NULL CONSTRAINT FK_Equip_Station REFERENCES traitement.Station(id_station),
    code                   VARCHAR(20)   NOT NULL CONSTRAINT UQ_Equip_Code UNIQUE,
    nom                    NVARCHAR(100) NOT NULL,
    type_equipement        VARCHAR(13)   NOT NULL CONSTRAINT CK_Equip_Type CHECK (type_equipement IN ('POMPE','POMPE_DOSEUSE','FILTRE')),
    annee_mise_service     SMALLINT      NOT NULL,
    seuil_vibration_mm_s   DECIMAL(4,1)  NULL                -- zone d'alarme (classes de sévérité ISO 10816)
);

CREATE TABLE traitement.Mesure_Equipement (
    id_equipement         INT          NOT NULL CONSTRAINT FK_MesEq_Equip REFERENCES traitement.Equipement(id_equipement),
    date_mesure           DATE         NOT NULL,
    vibration_mm_s        DECIMAL(5,2) NULL,
    temperature_palier_c  DECIMAL(5,1) NULL,
    courant_a             DECIMAL(6,1) NULL,
    debit_m3h             DECIMAL(7,1) NULL,
    perte_charge_m        DECIMAL(4,2) NULL,              -- filtres : colmatage
    heures_marche         DECIMAL(4,1) NOT NULL CONSTRAINT DF_MesEq_Heures DEFAULT 24,
    CONSTRAINT PK_Mesure_Equipement PRIMARY KEY (id_equipement, date_mesure)
);

CREATE TABLE traitement.Panne (
    id_panne        INT IDENTITY(1,1) CONSTRAINT PK_Panne PRIMARY KEY,
    id_equipement   INT           NOT NULL CONSTRAINT FK_Panne_Equip REFERENCES traitement.Equipement(id_equipement),
    date_panne      DATE          NOT NULL,
    duree_arret_h   SMALLINT      NOT NULL,
    type_panne      NVARCHAR(60)  NOT NULL,
    description     NVARCHAR(200) NULL
);

CREATE TABLE traitement.Lot_Production (           -- un lot = la production d'une station sur une journée
    id_lot                 INT IDENTITY(1,1) CONSTRAINT PK_Lot PRIMARY KEY,
    id_station             INT           NOT NULL CONSTRAINT FK_Lot_Station REFERENCES traitement.Station(id_station),
    date_production        DATE          NOT NULL,
    volume_m3              INT           NOT NULL,
    conforme               BIT           NOT NULL,
    motif_non_conformite   NVARCHAR(300) NULL,
    CONSTRAINT UQ_Lot UNIQUE (id_station, date_production)
);

CREATE TABLE traitement.Recommandation_Dosage (
    id_recommandation       INT IDENTITY(1,1) CONSTRAINT PK_Reco PRIMARY KEY,
    id_station              INT           NOT NULL CONSTRAINT FK_Reco_Station REFERENCES traitement.Station(id_station),
    date_cible              DATE          NOT NULL,
    origine                 VARCHAR(5)    NOT NULL CONSTRAINT CK_Reco_Origine CHECK (origine IN ('IA','REGLE')),
    dose_coagulant_mg_l     DECIMAL(5,1)  NOT NULL,
    dose_cap_mg_l           DECIMAL(5,1)  NOT NULL,
    dose_chlore_mg_l        DECIMAL(4,2)  NOT NULL,
    taux_denitratation_pct  DECIMAL(5,1)  NOT NULL,
    turbidite_prevue        DECIMAL(5,2)  NULL,
    thm_prevu               DECIMAL(6,1)  NULL,
    chlore_residuel_prevu   DECIMAL(4,2)  NULL,
    nitrates_prevu          DECIMAL(6,2)  NULL,
    cout_prevu_dh           DECIMAL(10,2) NOT NULL,
    cout_operateur_dh       DECIMAL(10,2) NULL,            -- coût réel du même jour avec les doses de l'opérateur
    id_entrainement         INT           NULL,
    statut                  VARCHAR(9)    NOT NULL CONSTRAINT DF_Reco_Statut DEFAULT 'PROPOSEE'
                            CONSTRAINT CK_Reco_Statut CHECK (statut IN ('PROPOSEE','APPLIQUEE','REJETEE')),
    CONSTRAINT UQ_Reco UNIQUE (id_station, date_cible, origine)
);
GO

/* =====================================================================================
   6. PILOTAGE : incidents, alertes, interventions, notifications
   ===================================================================================== */
CREATE TABLE pilotage.Alerte (
    id_alerte      BIGINT IDENTITY(1,1) CONSTRAINT PK_Alerte PRIMARY KEY,
    date_alerte    DATE          NOT NULL,
    horodatage     DATETIME2(0)  NOT NULL CONSTRAINT DF_Alerte_Horo DEFAULT SYSDATETIME(),
    categorie      VARCHAR(15)   NOT NULL CONSTRAINT CK_Alerte_Cat CHECK (categorie IN
                   ('NON_CONFORMITE','DEPASSEMENT','POLLUTION','PROPAGATION','EUTROPHISATION','MICROBIOLOGIE',
                    'TRAITEMENT','MAINTENANCE','DONNEE_CAPTEUR','DERIVE_MODELE','EPISODE_BASSIN')),
    niveau         VARCHAR(9)    NOT NULL CONSTRAINT CK_Alerte_Niveau CHECK (niveau IN ('Info','Attention','Critique')),
    origine        VARCHAR(7)    NOT NULL CONSTRAINT CK_Alerte_Origine CHECK (origine IN ('REGLE','IA','LABO','TRIGGER')),
    id_point       INT           NULL CONSTRAINT FK_Alerte_Point REFERENCES terrain.Point_Surveillance(id_point),
    id_station     INT           NULL CONSTRAINT FK_Alerte_Station REFERENCES traitement.Station(id_station),
    id_equipement  INT           NULL CONSTRAINT FK_Alerte_Equip REFERENCES traitement.Equipement(id_equipement),
    message        NVARCHAR(500) NOT NULL,
    traitee        BIT           NOT NULL CONSTRAINT DF_Alerte_Traitee DEFAULT 0
);

CREATE TABLE pilotage.Incident (
    id_incident            INT IDENTITY(1,1) CONSTRAINT PK_Incident PRIMARY KEY,
    date_detection         DATE          NOT NULL,
    id_point_detection     INT           NOT NULL CONSTRAINT FK_Inc_Point REFERENCES terrain.Point_Surveillance(id_point),
    origine_detection      VARCHAR(5)    NOT NULL CONSTRAINT CK_Inc_Origine CHECK (origine_detection IN ('IA','REGLE','LABO')),
    score                  FLOAT         NULL,
    signature_observee     NVARCHAR(MAX) NULL CONSTRAINT CK_Inc_Json CHECK (signature_observee IS NULL OR ISJSON(signature_observee) = 1),
    id_source_presumee     INT           NULL CONSTRAINT FK_Inc_Source REFERENCES terrain.Source_Pollution(id_source),
    methode_tracage        VARCHAR(9)    NULL CONSTRAINT CK_Inc_Methode CHECK (methode_tracage IN ('IA','SIGNATURE')),
    confiance              FLOAT         NULL,
    statut                 VARCHAR(13)   NOT NULL CONSTRAINT DF_Inc_Statut DEFAULT 'OUVERT'
                           CONSTRAINT CK_Inc_Statut CHECK (statut IN ('OUVERT','EN_ENQUETE','CONFIRME','CLOS','FAUSSE_ALERTE')),
    id_evenement_reel      INT           NULL CONSTRAINT FK_Inc_Evt REFERENCES mesure.Evenement_Simule(id_evenement),
    CONSTRAINT UQ_Incident UNIQUE (date_detection, id_point_detection)
);

CREATE TABLE pilotage.Prevision_Propagation (
    id_incident          INT          NOT NULL CONSTRAINT FK_Prop_Incident REFERENCES pilotage.Incident(id_incident),
    id_point             INT          NOT NULL CONSTRAINT FK_Prop_Point REFERENCES terrain.Point_Surveillance(id_point),
    date_arrivee_prevue  DATE         NOT NULL,
    attenuation          DECIMAL(5,3) NOT NULL,          -- part de la perturbation qui atteint le point
    CONSTRAINT PK_Propagation PRIMARY KEY (id_incident, id_point)
);

CREATE TABLE pilotage.Intervention (
    id_intervention    INT IDENTITY(1,1) CONSTRAINT PK_Intervention PRIMARY KEY,
    type_intervention  VARCHAR(21)   NOT NULL CONSTRAINT CK_Interv_Type CHECK (type_intervention IN
                       ('PRELEVEMENT_RENFORCE','INSPECTION_SOURCE','MAINTENANCE','AJUSTEMENT_TRAITEMENT',
                        'FERMETURE_CAPTAGE','PURGE_RESEAU','ETALONNAGE_SONDE')),
    objet              NVARCHAR(250) NOT NULL,
    priorite           TINYINT       NOT NULL CONSTRAINT CK_Interv_Prio CHECK (priorite BETWEEN 1 AND 3),   -- 1 = urgent
    id_alerte          BIGINT        NULL CONSTRAINT FK_Interv_Alerte REFERENCES pilotage.Alerte(id_alerte),
    id_incident        INT           NULL CONSTRAINT FK_Interv_Incident REFERENCES pilotage.Incident(id_incident),
    id_point           INT           NULL CONSTRAINT FK_Interv_Point REFERENCES terrain.Point_Surveillance(id_point),
    id_station         INT           NULL CONSTRAINT FK_Interv_Station REFERENCES traitement.Station(id_station),
    id_equipement      INT           NULL CONSTRAINT FK_Interv_Equip REFERENCES traitement.Equipement(id_equipement),
    date_ouverture     DATE          NOT NULL,
    date_cloture       DATE          NULL,
    statut             VARCHAR(9)    NOT NULL CONSTRAINT DF_Interv_Statut DEFAULT 'OUVERTE'
                       CONSTRAINT CK_Interv_Statut CHECK (statut IN ('OUVERTE','EN_COURS','CLOTUREE')),
    CONSTRAINT CK_Interv_Cloture CHECK ((statut = 'CLOTUREE' AND date_cloture IS NOT NULL) OR (statut <> 'CLOTUREE' AND date_cloture IS NULL))
);

CREATE TABLE pilotage.Abonnement_Alerte (          -- qui reçoit quoi : routage des alertes multicanaux
    id_abonnement  INT IDENTITY(1,1) CONSTRAINT PK_Abonnement PRIMARY KEY,
    destinataire   NVARCHAR(100) NOT NULL,
    contact        NVARCHAR(120) MASKED WITH (FUNCTION = 'email()') NOT NULL,
    canal          VARCHAR(15)   NOT NULL CONSTRAINT CK_Abo_Canal CHECK (canal IN ('EMAIL','SMS','TABLEAU_DE_BORD')),
    categorie      VARCHAR(15)   NULL,                  -- NULL = toutes les catégories
    niveau_min     VARCHAR(9)    NOT NULL CONSTRAINT CK_Abo_Niveau CHECK (niveau_min IN ('Info','Attention','Critique')),
    id_station     INT           NULL CONSTRAINT FK_Abo_Station REFERENCES traitement.Station(id_station)
);

CREATE TABLE pilotage.Notification (
    id_notification  BIGINT IDENTITY(1,1) CONSTRAINT PK_Notification PRIMARY KEY,
    id_alerte        BIGINT       NOT NULL CONSTRAINT FK_Notif_Alerte REFERENCES pilotage.Alerte(id_alerte),
    id_abonnement    INT          NOT NULL CONSTRAINT FK_Notif_Abo REFERENCES pilotage.Abonnement_Alerte(id_abonnement),
    statut           VARCHAR(9)   NOT NULL CONSTRAINT DF_Notif_Statut DEFAULT 'A_ENVOYER'
                     CONSTRAINT CK_Notif_Statut CHECK (statut IN ('A_ENVOYER','ENVOYEE','ECHEC')),
    date_creation    DATETIME2(0) NOT NULL CONSTRAINT DF_Notif_Creation DEFAULT SYSDATETIME(),
    date_envoi       DATETIME2(0) NULL,
    CONSTRAINT UQ_Notification UNIQUE (id_alerte, id_abonnement)
);
GO

/* =====================================================================================
   7. INTELLIGENCE ARTIFICIELLE
   ===================================================================================== */
CREATE TABLE ia.Modele (
    id_modele      INT IDENTITY(1,1) CONSTRAINT PK_Modele PRIMARY KEY,
    code           VARCHAR(20)   NOT NULL CONSTRAINT UQ_Modele_Code UNIQUE,
    nom            NVARCHAR(100) NOT NULL,
    architecture   NVARCHAR(200) NOT NULL,
    sous_partie    CHAR(3)       NOT NULL CONSTRAINT CK_Modele_Partie CHECK (sous_partie IN ('5.1','5.2')),
    tache          NVARCHAR(200) NOT NULL,
    type_probleme  VARCHAR(15)   NOT NULL CONSTRAINT CK_Modele_Type CHECK (type_probleme IN
                   ('REGRESSION','CLASSIFICATION','ANOMALIE','OPTIMISATION'))
);

CREATE TABLE ia.Entrainement (
    id_entrainement   INT IDENTITY(1,1) CONSTRAINT PK_Entrainement PRIMARY KEY,
    id_modele         INT           NOT NULL CONSTRAINT FK_Entr_Modele REFERENCES ia.Modele(id_modele),
    date_entrainement DATETIME2(0)  NOT NULL CONSTRAINT DF_Entr_Date DEFAULT SYSDATETIME(),
    duree_s           DECIMAL(8,1)  NULL,
    nb_epoques        INT           NULL,
    nb_app            INT           NULL,
    nb_test           INT           NULL,
    hyperparametres   NVARCHAR(MAX) NULL CONSTRAINT CK_Entr_Hyper CHECK (hyperparametres IS NULL OR ISJSON(hyperparametres) = 1),
    metriques         NVARCHAR(MAX) NOT NULL CONSTRAINT CK_Entr_Metriques CHECK (ISJSON(metriques) = 1),
    fichier_modele    NVARCHAR(260) NULL,
    en_production     BIT           NOT NULL CONSTRAINT DF_Entr_Prod DEFAULT 1
);

CREATE TABLE ia.Prevision (
    id_prevision     BIGINT IDENTITY(1,1) CONSTRAINT PK_Prevision PRIMARY KEY,
    id_entrainement  INT          NOT NULL CONSTRAINT FK_Prev_Entr REFERENCES ia.Entrainement(id_entrainement),
    type_prevision   VARCHAR(22)  NOT NULL CONSTRAINT CK_Prev_Type CHECK (type_prevision IN
                     ('TURBIDITE_CAPTAGE','COT_CAPTAGE','AMMONIUM_CAPTAGE','CHLOROPHYLLE_RETENUE','RISQUE_ECOLI')),
    id_point         INT          NOT NULL CONSTRAINT FK_Prev_Point REFERENCES terrain.Point_Surveillance(id_point),
    date_generation  DATE         NOT NULL,
    date_cible       DATE         NOT NULL,
    horizon_j        TINYINT      NOT NULL,
    valeur           FLOAT        NOT NULL,
    borne_basse      FLOAT        NULL,
    borne_haute      FLOAT        NULL
);

CREATE TABLE ia.Score_Anomalie (
    id_score         BIGINT IDENTITY(1,1) CONSTRAINT PK_Score PRIMARY KEY,
    id_entrainement  INT           NOT NULL CONSTRAINT FK_Score_Entr REFERENCES ia.Entrainement(id_entrainement),
    type_objet       VARCHAR(10)   NOT NULL CONSTRAINT CK_Score_Type CHECK (type_objet IN ('POINT','EQUIPEMENT')),
    id_objet         INT           NOT NULL,
    date_score       DATE          NOT NULL,
    score            FLOAT         NOT NULL,
    seuil            FLOAT         NOT NULL,
    est_anomalie     BIT           NOT NULL,
    detail           NVARCHAR(MAX) NULL CONSTRAINT CK_Score_Detail CHECK (detail IS NULL OR ISJSON(detail) = 1),
    CONSTRAINT UQ_Score UNIQUE (id_entrainement, type_objet, id_objet, date_score)
);

CREATE TABLE ia.Tracage (                          -- probabilités de provenance données par le réseau de traçage
    id_tracage       BIGINT IDENTITY(1,1) CONSTRAINT PK_Tracage PRIMARY KEY,
    id_entrainement  INT     NOT NULL CONSTRAINT FK_Trac_Entr REFERENCES ia.Entrainement(id_entrainement),
    id_point         INT     NOT NULL CONSTRAINT FK_Trac_Point REFERENCES terrain.Point_Surveillance(id_point),
    date_detection   DATE    NOT NULL,
    id_source        INT     NOT NULL CONSTRAINT FK_Trac_Source REFERENCES terrain.Source_Pollution(id_source),
    probabilite      FLOAT   NOT NULL CONSTRAINT CK_Trac_Proba CHECK (probabilite BETWEEN 0 AND 1),
    rang             TINYINT NOT NULL
);
GO

/* =====================================================================================
   8. AUDIT ET SÉCURITÉ
   ===================================================================================== */
CREATE TABLE audit.Journal_Erreur (
    id_erreur    INT IDENTITY(1,1) CONSTRAINT PK_Journal_Erreur PRIMARY KEY,
    horodatage   DATETIME2(0)   NOT NULL CONSTRAINT DF_JErr_Horo DEFAULT SYSDATETIME(),
    utilisateur  SYSNAME        NOT NULL CONSTRAINT DF_JErr_User DEFAULT SUSER_SNAME(),
    procedure_   SYSNAME        NULL,
    numero       INT            NULL,
    message      NVARCHAR(2000) NULL
);

CREATE TABLE audit.Journal_Operation (
    id_operation  BIGINT IDENTITY(1,1) CONSTRAINT PK_Journal_Operation PRIMARY KEY,
    horodatage    DATETIME2(0)  NOT NULL CONSTRAINT DF_JOp_Horo DEFAULT SYSDATETIME(),
    utilisateur   SYSNAME       NOT NULL CONSTRAINT DF_JOp_User DEFAULT SUSER_SNAME(),
    operation     VARCHAR(40)   NOT NULL,
    objet         NVARCHAR(200) NULL,
    detail        NVARCHAR(MAX) NULL
);

CREATE TABLE audit.Journal_DDL (
    id_ddl       INT IDENTITY(1,1) CONSTRAINT PK_Journal_DDL PRIMARY KEY,
    horodatage   DATETIME2(0)  NOT NULL CONSTRAINT DF_JDDL_Horo DEFAULT SYSDATETIME(),
    utilisateur  SYSNAME       NOT NULL,
    evenement    NVARCHAR(100) NOT NULL,
    objet        NVARCHAR(256) NULL,
    commande     NVARCHAR(MAX) NULL
);

CREATE TABLE audit.Execution_Traitement (
    id_execution  INT IDENTITY(1,1) CONSTRAINT PK_Execution PRIMARY KEY,
    date_cible    DATE           NOT NULL,
    debut         DATETIME2(3)   NOT NULL CONSTRAINT DF_Exec_Debut DEFAULT SYSDATETIME(),
    fin           DATETIME2(3)   NULL,
    statut        VARCHAR(8)     NOT NULL CONSTRAINT CK_Exec_Statut CHECK (statut IN ('EN_COURS','SUCCES','PARTIEL','ECHEC')),
    message       NVARCHAR(1000) NULL
);

CREATE TABLE audit.Etape_Traitement (
    id_etape      INT IDENTITY(1,1) CONSTRAINT PK_Etape_Traitement PRIMARY KEY,
    id_execution  INT            NOT NULL CONSTRAINT FK_EtapeT_Exec REFERENCES audit.Execution_Traitement(id_execution),
    ordre         TINYINT        NOT NULL,
    etape         NVARCHAR(60)   NOT NULL,
    statut        VARCHAR(6)     NOT NULL CONSTRAINT CK_EtapeT_Statut CHECK (statut IN ('SUCCES','ECHEC')),
    duree_ms      INT            NOT NULL,
    lignes        INT            NULL,
    message       NVARCHAR(1000) NULL
);

CREATE TABLE secu.Utilisateur_Station (            -- périmètre des exploitants : Row-Level Security
    nom_utilisateur  SYSNAME NOT NULL,
    id_station       INT     NOT NULL CONSTRAINT FK_UtilSt_Station REFERENCES traitement.Station(id_station),
    CONSTRAINT PK_Utilisateur_Station PRIMARY KEY (nom_utilisateur, id_station)
);
GO

/* =====================================================================================
   9. INDEX
   ===================================================================================== */
CREATE INDEX IX_Sonde_Date ON mesure.Mesure_Sonde (date_mesure) INCLUDE (turbidite_ntu, nitrates_mg_l, ammonium_mg_l, chlorophylle_ug_l);
CREATE INDEX IX_Prel_Date ON mesure.Prelevement (date_prelevement, id_point) INCLUDE (statut);
-- index columnstore : agrégats sur des dizaines de milliers de résultats d'analyses (conformité, tendances)
CREATE NONCLUSTERED COLUMNSTORE INDEX NCCI_Resultat ON mesure.Resultat_Analyse (id_prelevement, id_parametre, valeur, est_conforme, classe_qualite);
CREATE INDEX IX_Expl_Date ON traitement.Exploitation (date_exploitation, id_station);
CREATE INDEX IX_MesEq_Date ON traitement.Mesure_Equipement (date_mesure);
CREATE INDEX IX_MesRes_Date ON reseau.Mesure_Reseau (date_mesure);
-- index filtrés : seules les lignes « vivantes » sont indexées
CREATE INDEX IX_Alerte_NonTraitee ON pilotage.Alerte (date_alerte DESC, niveau) INCLUDE (categorie, message) WHERE traitee = 0;
CREATE INDEX IX_Notif_AEnvoyer ON pilotage.Notification (date_creation) WHERE statut = 'A_ENVOYER';
CREATE INDEX IX_Interv_Ouverte ON pilotage.Intervention (priorite, date_ouverture) WHERE statut <> 'CLOTUREE';
CREATE INDEX IX_Prev_Cible ON ia.Prevision (type_prevision, id_point, date_cible) INCLUDE (valeur, horizon_j, id_entrainement);
CREATE INDEX IX_Score_Objet ON ia.Score_Anomalie (type_objet, id_objet, date_score) INCLUDE (score, seuil, est_anomalie);
CREATE INDEX IX_Score_Entr ON ia.Score_Anomalie (id_entrainement);
CREATE INDEX IX_Tracage_Point ON ia.Tracage (id_point, date_detection, rang);
GO
PRINT N'01 — Tables, contraintes et index créés.';
GO

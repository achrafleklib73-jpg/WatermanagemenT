/* =====================================================================================
   SIGIE-Q — Fichier 02 : données de référence
   Les noms géographiques situent le cas d'étude (bassin de l'Oum Er-Rbia, nappes du Tadla et
   de Berrechid) ; les ouvrages, sources et toutes les mesures sont FICTIFS et simulés.
   Normes : valeurs indicatives inspirées de la NM 03.7.001 (eau d'alimentation humaine),
   des lignes directrices de l'OMS et de la directive (UE) 2020/2184 — voir docs/ETAT_DE_L_ART.md.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE QualiteEau;
GO

/* ---------------------------------------------------------------- Paramètres de configuration */
INSERT INTO ref.Parametre (code, valeur, unite, description) VALUES
('VITESSE_PROPAGATION_KM_J',   45,    N'km/jour', N'Vitesse moyenne de transfert d''une pollution le long de l''oued'),
('LONGUEUR_ATTENUATION_KM',   140,    N'km',      N'Distance caractéristique de dilution / dégradation (polluants chimiques)'),
('LONGUEUR_ATTENUATION_MICRO_KM', 40, N'km',      N'Distance caractéristique de disparition des bactéries fécales'),
('FACTEUR_DILUTION_RETENUE',    0.35, NULL,       N'Part d''une perturbation qui subsiste après mélange dans la retenue'),
('SEUIL_TURBIDITE_BRUTE_NTU',  30,    N'NTU',     N'Alerte eau brute : turbidité au captage'),
('SEUIL_AMMONIUM_MG_L',         0.5,  N'mg/L',    N'Alerte sonde : ammonium (rejet d''eaux usées)'),
('SEUIL_CONDUCTIVITE_US',    1400,    N'µS/cm',   N'Alerte sonde : conductivité (rejet industriel salin)'),
('SEUIL_OXYGENE_MIN_MG_L',      5,    N'mg/L',    N'Alerte sonde : oxygène dissous minimal (vie aquatique)'),
('SEUIL_NITRATES_MG_L',        35,    N'mg/L',    N'Alerte sonde : nitrates (lessivage agricole)'),
('SEUIL_CHLOROPHYLLE_BLOOM',   25,    N'µg/L',    N'Efflorescence algale : chlorophylle a (seuil hypereutrophe OCDE)'),
('SEUIL_PHYCOCYANINE_UG_L',     6,    N'µg/L',    N'Alerte cyanobactéries (pigment phycocyanine)'),
('SEUIL_RISQUE_ECOLI',          0.5,  NULL,       N'Probabilité IA de contamination fécale déclenchant un prélèvement renforcé'),
('OBJECTIF_TURBIDITE_SORTIE',   0.5,  N'NTU',     N'Objectif interne de turbidité de l''eau filtrée (norme : 1 NTU)'),
('OBJECTIF_CHLORE_MIN',         0.3,  N'mg/L',    N'Chlore résiduel minimal en sortie de station'),
('OBJECTIF_CHLORE_MAX',         1.0,  N'mg/L',    N'Chlore résiduel maximal (goût, sous-produits)'),
('OBJECTIF_THM_MAX',           80,    N'µg/L',    N'Objectif interne trihalométhanes (norme : 100 µg/L)'),
('OBJECTIF_NITRATES_MAX',      45,    N'mg/L',    N'Objectif interne nitrates eau produite (norme : 50 mg/L)'),
('OBJECTIF_PESTICIDES_MAX',     0.3,  N'µg/L',    N'Objectif interne pesticides totaux (norme : 0,5 µg/L)'),
('OBJECTIF_ALUMINIUM_MAX',    150,    N'µg/L',    N'Objectif interne aluminium résiduel (norme : 200 µg/L)'),
('PRIX_KWH_DH',                 1.1,  N'DH/kWh',  N'Prix moyen de l''électricité'),
('SEL_KG_PAR_M3_RESINE',        0.25, N'kg/m³',   N'Sel de régénération par m³ passé sur résine (dénitratation)'),
('DECROISSANCE_CHLORE_H',       0.015,N'1/h',     N'Constante de décroissance du chlore dans le réseau à 20 °C'),
('DELAI_LABO_J',                2,    N'jours',   N'Délai moyen d''obtention d''un résultat microbiologique'),
('TOLERANCE_DERIVE',            1.25, NULL,       N'Une erreur récente > tolérance x erreur de référence signale une dérive'),
('SEUIL_SIMILARITE_TRACAGE',    0.60, NULL,       N'Similarité cosinus minimale pour attribuer une pollution à une source'),
('MODE_DETECTION_POLLUTION',    2,    NULL,       N'1 = règle seule ; 2 = IA si elle a noté la journée, sinon règle (secours) ; 3 = IA + règle'),
('FACTEUR_EPISODE_BASSIN',      1.5,  NULL,       N'Référence amont anormale : un point aval n''est retenu que si son score dépasse ce facteur x le score de la référence'),
('SEUIL_VIBRATION_ALERTE',      4.5,  N'mm/s',    N'Vibration : zone « fonctionnement limité » (classes ISO 10816, machines moyennes)'),
('SEUIL_PERTE_CHARGE_M',        2.2,  N'm',       N'Perte de charge maximale d''un filtre avant lavage');

/* ---------------------------------------------------------------- Calendrier (2 ans jusqu'à hier) */
DECLARE @fin DATE = DATEADD(DAY, -1, CAST(GETDATE() AS DATE));
DECLARE @debut DATE = DATEADD(DAY, -729, @fin);
WITH n AS (SELECT TOP (DATEDIFF(DAY, @debut, @fin) + 1) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS i
           FROM sys.all_objects a CROSS JOIN sys.all_objects b)
INSERT INTO ref.Calendrier (date_jour, annee, mois, jour_annee, jour_semaine, saison, campagne_sucriere, periode_fertilisation)
SELECT d, YEAR(d), MONTH(d), DATEPART(DAYOFYEAR, d), (DATEPART(WEEKDAY, d) + @@DATEFIRST - 2) % 7 + 1,
       CASE WHEN MONTH(d) IN (12,1,2) THEN 'HIVER' WHEN MONTH(d) IN (3,4,5) THEN 'PRINTEMPS'
            WHEN MONTH(d) IN (6,7,8) THEN 'ETE' ELSE 'AUTOMNE' END,
       IIF(MONTH(d) BETWEEN 4 AND 7, 1, 0),
       IIF(MONTH(d) IN (11,12,1,2,3,4), 1, 0)
FROM n CROSS APPLY (SELECT DATEADD(DAY, n.i, @debut) AS d) x;

/* ---------------------------------------------------------------- Paramètres de qualité */
INSERT INTO ref.Classe_Qualite (classe, libelle, couleur) VALUES
(1, N'Excellente', '#1f6fb2'), (2, N'Bonne', '#2e9e5b'), (3, N'Moyenne', '#e3b62e'), (4, N'Mauvaise', '#e3742e'), (5, N'Très mauvaise', '#c4302b');

INSERT INTO ref.Parametre_Qualite (code, nom, unite, famille, sens_degradation, mesure_sonde, limite_quantification) VALUES
('TEMP',  N'Température',                 N'°C',          'PHYSICO_CHIMIQUE', '+', 1, NULL),
('PH',    N'pH',                          N'unité pH',    'PHYSICO_CHIMIQUE', '+', 1, NULL),
('COND',  N'Conductivité',                N'µS/cm',       'PHYSICO_CHIMIQUE', '+', 1, NULL),
('TURB',  N'Turbidité',                   N'NTU',         'PHYSICO_CHIMIQUE', '+', 1, 0.05),
('O2',    N'Oxygène dissous',             N'mg/L',        'PHYSICO_CHIMIQUE', '-', 1, NULL),
('DBO5',  N'Demande biochimique en oxygène (5 j)', N'mg O2/L', 'PHYSICO_CHIMIQUE', '+', 0, 1),
('DCO',   N'Demande chimique en oxygène', N'mg O2/L',     'PHYSICO_CHIMIQUE', '+', 0, 5),
('COT',   N'Carbone organique total',     N'mg/L',        'PHYSICO_CHIMIQUE', '+', 1, 0.3),
('NO3',   N'Nitrates',                    N'mg/L',        'NUTRIMENT',        '+', 1, 0.5),
('NH4',   N'Ammonium',                    N'mg/L',        'NUTRIMENT',        '+', 1, 0.02),
('PTOT',  N'Phosphore total',             N'mg/L',        'NUTRIMENT',        '+', 0, 0.01),
('CHLA',  N'Chlorophylle a',              N'µg/L',        'BIOLOGIQUE',       '+', 1, 0.5),
('PHYCO', N'Phycocyanine (cyanobactéries)', N'µg/L',      'BIOLOGIQUE',       '+', 1, 0.1),
('CYANO', N'Cyanobactéries',              N'cellules/mL', 'BIOLOGIQUE',       '+', 0, 100),
('MCLR',  N'Microcystines',               N'µg/L',        'BIOLOGIQUE',       '+', 0, 0.1),
('ECOLI', N'Escherichia coli',            N'UFC/100 mL',  'MICROBIOLOGIQUE',  '+', 0, 1),
('COLIT', N'Coliformes totaux',           N'UFC/100 mL',  'MICROBIOLOGIQUE',  '+', 0, 1),
('ENTERO',N'Entérocoques intestinaux',    N'UFC/100 mL',  'MICROBIOLOGIQUE',  '+', 0, 1),
('PB',    N'Plomb',                       N'µg/L',        'METAL',            '+', 0, 1),
('CD',    N'Cadmium',                     N'µg/L',        'METAL',            '+', 0, 0.2),
('CR',    N'Chrome total',                N'µg/L',        'METAL',            '+', 0, 2),
('AS',    N'Arsenic',                     N'µg/L',        'METAL',            '+', 0, 1),
('PEST',  N'Pesticides (total)',          N'µg/L',        'PESTICIDE',        '+', 0, 0.02),
('PFAS',  N'PFAS (somme)',                N'µg/L',        'EMERGENT',         '+', 0, 0.005),
('CL2',   N'Chlore libre résiduel',       N'mg/L',        'TRAITEMENT',       '+', 0, 0.05),
('AL',    N'Aluminium',                   N'µg/L',        'TRAITEMENT',       '+', 0, 10),
('THM',   N'Trihalométhanes (total)',     N'µg/L',        'TRAITEMENT',       '+', 0, 1);

/* Normes (indicatives). EAU_POTABLE : eau distribuée ; EAU_BRUTE : ressource destinée à la potabilisation. */
INSERT INTO ref.Norme (id_parametre, usage, valeur_min, valeur_max, reference)
SELECT p.id_parametre, v.usage, v.mini, v.maxi, v.ref
FROM (VALUES
 ('PH',    'EAU_POTABLE', 6.5,  8.5,    N'NM 03.7.001'),
 ('COND',  'EAU_POTABLE', NULL, 2700,   N'NM 03.7.001'),
 ('TURB',  'EAU_POTABLE', NULL, 1,      N'Objectif sortie de station (OMS) ; 5 NTU au robinet'),
 ('NO3',   'EAU_POTABLE', NULL, 50,     N'NM 03.7.001 ; OMS'),
 ('NH4',   'EAU_POTABLE', NULL, 0.5,    N'NM 03.7.001'),
 ('ECOLI', 'EAU_POTABLE', NULL, 0,      N'NM 03.7.001 : 0 UFC/100 mL'),
 ('COLIT', 'EAU_POTABLE', NULL, 0,      N'NM 03.7.001 : 0 UFC/100 mL'),
 ('ENTERO','EAU_POTABLE', NULL, 0,      N'NM 03.7.001 : 0 UFC/100 mL'),
 ('PB',    'EAU_POTABLE', NULL, 10,     N'NM 03.7.001 ; OMS'),
 ('CD',    'EAU_POTABLE', NULL, 3,      N'NM 03.7.001 ; OMS'),
 ('CR',    'EAU_POTABLE', NULL, 50,     N'NM 03.7.001 ; OMS'),
 ('AS',    'EAU_POTABLE', NULL, 10,     N'NM 03.7.001 ; OMS'),
 ('PEST',  'EAU_POTABLE', NULL, 0.5,    N'Total pesticides (UE 2020/2184)'),
 ('MCLR',  'EAU_POTABLE', NULL, 1,      N'Microcystine-LR (OMS)'),
 ('CL2',   'EAU_POTABLE', 0.1,  1.0,    N'Plage de conduite (chlore résiduel)'),
 ('AL',    'EAU_POTABLE', NULL, 200,    N'NM 03.7.001 ; UE 2020/2184'),
 ('THM',   'EAU_POTABLE', NULL, 100,    N'NM 03.7.001 ; UE 2020/2184'),
 ('NO3',   'EAU_BRUTE',   NULL, 50,     N'Eau brute à potabiliser (indicatif)'),
 ('NH4',   'EAU_BRUTE',   NULL, 1.5,    N'Eau brute à potabiliser (indicatif)'),
 ('ECOLI', 'EAU_BRUTE',   NULL, 20000,  N'Eau brute à potabiliser, traitement poussé (indicatif)'),
 ('PB',    'EAU_BRUTE',   NULL, 50,     N'Eau brute à potabiliser (indicatif)'),
 ('CD',    'EAU_BRUTE',   NULL, 5,      N'Eau brute à potabiliser (indicatif)'),
 ('CR',    'EAU_BRUTE',   NULL, 50,     N'Eau brute à potabiliser (indicatif)'),
 ('AS',    'EAU_BRUTE',   NULL, 50,     N'Eau brute à potabiliser (indicatif)'),
 ('PEST',  'EAU_BRUTE',   NULL, 5,      N'Eau brute à potabiliser (indicatif)'),
 ('DBO5',  'EAU_BRUTE',   NULL, 7,      N'Eau brute à potabiliser (indicatif)'),
 ('CYANO', 'EAU_BRUTE',   NULL, 20000,  N'Seuil d''alerte cyanobactéries (indicatif, OMS)')
) v(code, usage, mini, maxi, ref)
JOIN ref.Parametre_Qualite p ON p.code = v.code;

/* Grille de qualité des eaux de surface : bornes des classes 1 à 4 (indicatives). */
INSERT INTO ref.Grille_Qualite (id_parametre, classe, borne)
SELECT p.id_parametre, v.classe, v.borne
FROM (VALUES
 ('O2',1,7),('O2',2,5),('O2',3,3),('O2',4,1),
 ('COND',1,750),('COND',2,1300),('COND',3,2700),('COND',4,3000),
 ('DBO5',1,3),('DBO5',2,5),('DBO5',3,10),('DBO5',4,25),
 ('DCO',1,20),('DCO',2,25),('DCO',3,40),('DCO',4,80),
 ('NO3',1,10),('NO3',2,25),('NO3',3,50),('NO3',4,100),
 ('NH4',1,0.1),('NH4',2,0.5),('NH4',3,2),('NH4',4,8),
 ('PTOT',1,0.1),('PTOT',2,0.3),('PTOT',3,0.5),('PTOT',4,3),
 ('ECOLI',1,20),('ECOLI',2,2000),('ECOLI',3,20000),('ECOLI',4,100000),
 ('CHLA',1,2.5),('CHLA',2,10),('CHLA',3,30),('CHLA',4,110),
 ('CYANO',1,2000),('CYANO',2,20000),('CYANO',3,100000),('CYANO',4,1000000),
 ('PB',1,10),('PB',2,25),('PB',3,50),('PB',4,100),
 ('CD',1,1),('CD',2,3),('CD',3,5),('CD',4,10),
 ('CR',1,25),('CR',2,50),('CR',3,100),('CR',4,300),
 ('AS',1,10),('AS',2,25),('AS',3,50),('AS',4,100),
 ('PEST',1,0.1),('PEST',2,0.5),('PEST',3,2),('PEST',4,5)
) v(code, classe, borne)
JOIN ref.Parametre_Qualite p ON p.code = v.code;

/* ---------------------------------------------------------------- Traitement et réseau (5.2) */
INSERT INTO traitement.Station (code, nom, type_ressource, capacite_m3j, filiere, mise_en_service) VALUES
('ST-OER', N'Station de traitement des eaux de surface (pilote)', 'SURFACE', 250000,
 N'Captage -> coagulation-floculation (sulfate d''aluminium) -> décantation -> filtration sur sable -> charbon actif en poudre (à la demande) -> désinfection au chlore', 1987),
('ST-NAP', N'Station de traitement des eaux souterraines', 'SOUTERRAINE', 30000,
 N'Forages -> dénitratation partielle par échange d''ions -> mélange -> désinfection au chlore', 2008);

INSERT INTO traitement.Etape_Filiere (id_station, ordre, nom, role) VALUES
(1, 1, N'Captage',                 N'Prise d''eau dans la retenue ; fermeture possible si pollution en approche'),
(1, 2, N'Coagulation-floculation', N'Le sulfate d''aluminium agglomère les particules et une partie de la matière organique'),
(1, 3, N'Décantation',             N'Les flocs se déposent : la turbidité chute'),
(1, 4, N'Filtration sur sable',    N'Retient les particules restantes ; lavage quand la perte de charge est trop forte'),
(1, 5, N'Charbon actif en poudre', N'Adsorbe pesticides, micropolluants, goûts et odeurs (algues)'),
(1, 6, N'Désinfection',            N'Le chlore inactive les micro-organismes ; un résiduel protège le réseau'),
(2, 1, N'Forages',                 N'Pompage dans la nappe de Berrechid'),
(2, 2, N'Dénitratation',           N'Une partie du débit passe sur résine échangeuse d''ions, puis est mélangée'),
(2, 3, N'Désinfection',            N'Chloration avant mise en réservoir');

INSERT INTO traitement.Reactif (code, nom, usage, cout_dh_kg) VALUES
('ALUM', N'Sulfate d''aluminium',      N'Coagulant',                                   2.80),
('CAP',  N'Charbon actif en poudre',   N'Adsorption des pesticides, goûts et odeurs',  22.00),
('CL2',  N'Chlore gazeux',             N'Désinfection',                                 9.50),
('NACL', N'Chlorure de sodium',        N'Régénération des résines de dénitratation',   0.90);

INSERT INTO reseau.Reservoir (code, nom, capacite_m3, temps_sejour_h) VALUES
('R-NORD', N'Réservoir Nord', 120000, 18), ('R-SUD', N'Réservoir Sud', 80000, 24);
INSERT INTO reseau.Alimentation (id_station, id_reservoir, part_pct) VALUES (1, 1, 100), (1, 2, 60), (2, 2, 40);
INSERT INTO reseau.Secteur (code, nom, population, id_reservoir) VALUES
('SECT-A', N'Secteur Nord-A', 180000, 1), ('SECT-B', N'Secteur Nord-B', 140000, 1),
('SECT-C', N'Secteur Sud-C', 120000, 2),  ('SECT-D', N'Secteur Sud-D', 90000, 2);

INSERT INTO traitement.Equipement (id_station, code, nom, type_equipement, annee_mise_service, seuil_vibration_mm_s) VALUES
(1, 'P-EXH-1',  N'Pompe d''exhaure eau brute n°1',        'POMPE',         2009, 4.5),
(1, 'P-EXH-2',  N'Pompe d''exhaure eau brute n°2',        'POMPE',         2014, 4.5),
(1, 'P-REF-1',  N'Pompe de refoulement eau traitée n°1',  'POMPE',         2011, 4.5),
(1, 'P-REF-2',  N'Pompe de refoulement eau traitée n°2',  'POMPE',         2019, 4.5),
(1, 'DOS-CL-1', N'Pompe doseuse de chlore',               'POMPE_DOSEUSE', 2017, NULL),
(1, 'DOS-AL-1', N'Pompe doseuse de coagulant',            'POMPE_DOSEUSE', 2016, NULL),
(1, 'FILTRE-1', N'Filtre à sable n°1',                    'FILTRE',        1987, NULL),
(1, 'FILTRE-2', N'Filtre à sable n°2',                    'FILTRE',        1987, NULL),
(1, 'FILTRE-3', N'Filtre à sable n°3',                    'FILTRE',        2003, NULL),
(1, 'FILTRE-4', N'Filtre à sable n°4',                    'FILTRE',        2003, NULL),
(2, 'P-FOR-1',  N'Pompe de forage F1',                    'POMPE',         2008, 4.5),
(2, 'P-FOR-2',  N'Pompe de forage F2',                    'POMPE',         2012, 4.5),
(2, 'DOS-CL-2', N'Pompe doseuse de chlore (nappe)',       'POMPE_DOSEUSE', 2015, NULL);

/* ---------------------------------------------------------------- Terrain (5.1) */
INSERT INTO terrain.Bassin (nom, oued_principal, superficie_km2) VALUES (N'Bassin pilote de l''Oum Er-Rbia', N'Oum Er-Rbia', 35000);
INSERT INTO terrain.Masse_Eau (id_bassin, code, nom, type_masse) VALUES
(1, 'OER',      N'Oum Er-Rbia (cours moyen)',  'RIVIERE'),
(1, 'RET',      N'Retenue pilote',             'RETENUE'),
(1, 'NAP-TAD',  N'Nappe du Tadla',             'NAPPE'),
(1, 'NAP-BER',  N'Nappe de Berrechid',         'NAPPE');

INSERT INTO terrain.Point_Surveillance (code, nom, type_point, id_masse_eau, pk_km, latitude, longitude, sonde_continue, frequence_labo_j, id_station, id_secteur) VALUES
('OER-AMONT',      N'Oum Er-Rbia amont (référence)',      'RIVIERE',        1,   0, 32.9400, -5.6600, 1,  7, NULL, NULL),
('OER-AVAL-VILLE', N'Aval de l''agglomération',           'RIVIERE',        1,  45, 32.7600, -5.9900, 1,  7, NULL, NULL),
('OER-AVAL-INDUS', N'Aval de la zone industrielle',       'RIVIERE',        1,  90, 32.6100, -6.3100, 1,  7, NULL, NULL),
('OER-AVAL-AGRI',  N'Aval du périmètre irrigué',          'RIVIERE',        1, 150, 32.4500, -6.8200, 1,  7, NULL, NULL),
('RET-SURFACE',    N'Retenue — surface',                  'RETENUE',        2, 195, 32.6900, -7.3000, 1,  7, NULL, NULL),
('CAPTAGE-OER',    N'Prise d''eau de la station ST-OER',  'CAPTAGE',        2, 200, 32.7100, -7.3600, 1,  7, 1,    NULL),
('PZ-TADLA',       N'Piézomètre du Tadla',                'PIEZOMETRE',     3, NULL, 32.3500, -6.5500, 0, 28, NULL, NULL),
('PZ-BER-F1',      N'Forage de Berrechid F1',             'PIEZOMETRE',     4, NULL, 33.2600, -7.5800, 0, 14, 2,    NULL),
('PZ-BER-F2',      N'Forage de Berrechid F2',             'PIEZOMETRE',     4, NULL, 33.2400, -7.6100, 0, 14, 2,    NULL),
('SORTIE-ST-OER',  N'Sortie de la station ST-OER',        'SORTIE_STATION', NULL, NULL, 32.7150, -7.3700, 0, 7, 1, NULL),
('SORTIE-ST-NAP',  N'Sortie de la station ST-NAP',        'SORTIE_STATION', NULL, NULL, 33.2500, -7.5900, 0, 7, 2, NULL),
('RESEAU-NORD-A',  N'Robinet témoin — secteur Nord-A',    'RESEAU',         NULL, NULL, 33.5800, -7.6100, 0, 7, NULL, 1),
('RESEAU-SUD-C',   N'Robinet témoin — secteur Sud-C',     'RESEAU',         NULL, NULL, 33.5200, -7.6500, 0, 7, NULL, 3);

INSERT INTO terrain.Source_Pollution (code, nom, type_source, activite, id_masse_eau, pk_km, latitude, longitude, debit_rejet_m3j, autorisee, contact_exploitant) VALUES
('STEP-VILLE',    N'Station d''épuration de l''agglomération', 'DOMESTIQUE',   N'Rejet d''eaux usées traitées ; débordements par temps de pluie', 1,  30, 32.8100, -5.8900, 25000, 1, N'exploitation.step@exemple.ma'),
('SUCRERIE',      N'Sucrerie',                                 'INDUSTRIELLE', N'Agro-industrie : rejets organiques pendant la campagne de printemps', 1,  62, 32.7000, -6.1200,  8000, 1, N'environnement@sucrerie.exemple.ma'),
('TANNERIE',      N'Tanneries artisanales',                    'INDUSTRIELLE', N'Tannage au chrome : sels, chrome, matière organique',           1,  75, 32.6600, -6.2100,  1200, 0, N'cooperative.tanneurs@exemple.ma'),
('ZI-METAUX',     N'Zone industrielle — traitement de surface','INDUSTRIELLE', N'Galvanisation : plomb, cadmium, chrome, PFAS ; rejets acides',   1,  82, 32.6400, -6.2500,  3000, 1, N'hse@zone-industrielle.exemple.ma'),
('PERIM-IRRIGUE', N'Périmètre irrigué',                        'AGRICOLE',     N'Retours d''irrigation : nitrates, pesticides, phosphore, limons', 1, 120, 32.5200, -6.5600, NULL, 1, N'office.agricole@exemple.ma'),
('ELEVAGE',       N'Élevages et abattoir',                     'AGRICOLE',     N'Effluents d''élevage : ammonium, bactéries fécales, phosphore', 1, 165, 32.5300, -7.0100,   900, 1, N'abattoir@exemple.ma'),
('REJETS-DOUARS', N'Rejets non raccordés des douars',          'DOMESTIQUE',   N'Eaux usées brutes de villages non raccordés',                  1, 180, 32.6000, -7.1500,   600, 0, N'commune.rurale@exemple.ma');

/* Empreintes : apport au point de rejet pour une intensité 1 (concentrations ; O2 et pH : variation). */
INSERT INTO terrain.Signature_Source (id_source, id_parametre, apport)
SELECT s.id_source, p.id_parametre, v.apport
FROM (VALUES
 ('STEP-VILLE','NH4',4.0),('STEP-VILLE','ECOLI',40000),('STEP-VILLE','COLIT',150000),('STEP-VILLE','ENTERO',15000),
 ('STEP-VILLE','PTOT',1.5),('STEP-VILLE','DBO5',15),('STEP-VILLE','DCO',40),('STEP-VILLE','COT',6),('STEP-VILLE','TURB',8),
 ('STEP-VILLE','O2',-2.5),('STEP-VILLE','COND',250),
 ('SUCRERIE','COT',20),('SUCRERIE','DBO5',60),('SUCRERIE','DCO',150),('SUCRERIE','O2',-5),('SUCRERIE','TURB',15),
 ('SUCRERIE','NH4',0.6),('SUCRERIE','PTOT',0.3),('SUCRERIE','PH',-0.4),('SUCRERIE','COND',150),
 ('TANNERIE','CR',400),('TANNERIE','COND',1500),('TANNERIE','DCO',80),('TANNERIE','DBO5',25),('TANNERIE','COT',8),
 ('TANNERIE','NH4',2.0),('TANNERIE','TURB',10),('TANNERIE','O2',-2),('TANNERIE','PH',0.5),
 ('ZI-METAUX','PB',60),('ZI-METAUX','CD',12),('ZI-METAUX','CR',120),('ZI-METAUX','COND',600),('ZI-METAUX','PH',-1.0),
 ('ZI-METAUX','TURB',3),('ZI-METAUX','PFAS',0.3),('ZI-METAUX','COT',1),
 ('PERIM-IRRIGUE','NO3',30),('PERIM-IRRIGUE','PEST',3.0),('PERIM-IRRIGUE','PTOT',0.6),('PERIM-IRRIGUE','TURB',30),
 ('PERIM-IRRIGUE','COND',300),('PERIM-IRRIGUE','COT',3),
 ('ELEVAGE','NH4',3.0),('ELEVAGE','ECOLI',60000),('ELEVAGE','COLIT',200000),('ELEVAGE','ENTERO',30000),('ELEVAGE','PTOT',2.0),
 ('ELEVAGE','NO3',8),('ELEVAGE','COT',7),('ELEVAGE','DBO5',20),('ELEVAGE','DCO',45),('ELEVAGE','TURB',12),('ELEVAGE','O2',-2),
 ('REJETS-DOUARS','ECOLI',30000),('REJETS-DOUARS','COLIT',100000),('REJETS-DOUARS','ENTERO',10000),('REJETS-DOUARS','NH4',2.0),
 ('REJETS-DOUARS','PTOT',1.0),('REJETS-DOUARS','DBO5',10),('REJETS-DOUARS','DCO',25),('REJETS-DOUARS','COT',4),
 ('REJETS-DOUARS','TURB',5),('REJETS-DOUARS','O2',-1)
) v(code, param, apport)
JOIN terrain.Source_Pollution s ON s.code = v.code
JOIN ref.Parametre_Qualite p ON p.code = v.param;

/* ---------------------------------------------------------------- Graphe hydraulique (de la source au robinet) */
INSERT INTO terrain.Noeud (code, nom, type_noeud, id_objet)
SELECT code, nom, 'SOURCE', id_source FROM terrain.Source_Pollution
UNION ALL SELECT code, nom, 'POINT', id_point FROM terrain.Point_Surveillance WHERE type_point IN ('RIVIERE','RETENUE','CAPTAGE','PIEZOMETRE')
UNION ALL SELECT code, nom, 'STATION', id_station FROM traitement.Station
UNION ALL SELECT code, nom, 'RESERVOIR', id_reservoir FROM reseau.Reservoir
UNION ALL SELECT code, nom, 'SECTEUR', id_secteur FROM reseau.Secteur;

DECLARE @v FLOAT = (SELECT valeur FROM ref.Parametre WHERE code = 'VITESSE_PROPAGATION_KM_J');
DECLARE @Arc TABLE (de VARCHAR(20), vers VARCHAR(20), distance_km FLOAT, transit_h FLOAT);

-- 1) chaque source rejette vers le premier point de surveillance situé en aval
INSERT INTO @Arc
SELECT s.code, p.code, p.pk_km - s.pk_km, (p.pk_km - s.pk_km) / @v * 24
FROM terrain.Source_Pollution s
CROSS APPLY (SELECT TOP (1) code, pk_km FROM terrain.Point_Surveillance
             WHERE pk_km IS NOT NULL AND pk_km > s.pk_km ORDER BY pk_km) p;
-- 2) les points de l'oued s'enchaînent de l'amont vers le captage
INSERT INTO @Arc
SELECT code, suivant, pk_suivant - pk_km, (pk_suivant - pk_km) / @v * 24
FROM (SELECT code, pk_km, LEAD(code) OVER (ORDER BY pk_km) AS suivant, LEAD(pk_km) OVER (ORDER BY pk_km) AS pk_suivant
      FROM terrain.Point_Surveillance WHERE pk_km IS NOT NULL) x
WHERE suivant IS NOT NULL;
-- 3) captage et forages -> stations ; stations -> réservoirs ; réservoirs -> secteurs
INSERT INTO @Arc VALUES ('CAPTAGE-OER','ST-OER',2,4), ('PZ-BER-F1','ST-NAP',3,1), ('PZ-BER-F2','ST-NAP',4,1),
                        ('PZ-TADLA','OER-AVAL-AGRI',25,2160);   -- échanges lents nappe -> oued (drainage)
INSERT INTO @Arc
SELECT st.code, r.code, 35, 10 FROM reseau.Alimentation a
JOIN traitement.Station st ON st.id_station = a.id_station JOIN reseau.Reservoir r ON r.id_reservoir = a.id_reservoir;
INSERT INTO @Arc
SELECT r.code, se.code, 12, r.temps_sejour_h FROM reseau.Secteur se JOIN reseau.Reservoir r ON r.id_reservoir = se.id_reservoir;

INSERT INTO terrain.Ecoulement ($from_id, $to_id, distance_km, temps_transit_h)
SELECT n1.$node_id, n2.$node_id, a.distance_km, a.transit_h
FROM @Arc a JOIN terrain.Noeud n1 ON n1.code = a.de JOIN terrain.Noeud n2 ON n2.code = a.vers;

/* ---------------------------------------------------------------- Alertes : routage multicanal */
INSERT INTO pilotage.Abonnement_Alerte (destinataire, contact, canal, categorie, niveau_min, id_station) VALUES
(N'Cellule de veille qualité du bassin', N'veille.qualite@exemple.ma',  'EMAIL',           NULL,             'Attention', NULL),
(N'Astreinte station ST-OER',            N'astreinte.stoer@exemple.ma', 'SMS',             'TRAITEMENT',     'Critique',  1),
(N'Astreinte station ST-OER',            N'astreinte.stoer@exemple.ma', 'SMS',             'PROPAGATION',    'Attention', 1),
(N'Maintenance ST-OER',                  N'maintenance.stoer@exemple.ma','EMAIL',          'MAINTENANCE',    'Attention', 1),
(N'Astreinte station ST-NAP',            N'astreinte.stnap@exemple.ma', 'SMS',             'TRAITEMENT',     'Critique',  2),
(N'Autorité sanitaire',                  N'sante.environnement@exemple.ma','EMAIL',        'NON_CONFORMITE', 'Critique',  NULL),
(N'Salle de supervision',                N'supervision@exemple.ma',     'TABLEAU_DE_BORD', NULL,             'Info',      NULL);

/* ---------------------------------------------------------------- Registre des modèles d'IA */
INSERT INTO ia.Modele (code, nom, architecture, sous_partie, tache, type_probleme) VALUES
('GRU_QUALITE',   N'Prévision de la qualité au captage (GRU)',      N'GRU 32 unités sur 14 jours x 6 stations amont + pluie -> 3 paramètres x 3 jours', '5.1', N'Prévoir turbidité, COT et ammonium à J+1, J+2, J+3 au captage', 'REGRESSION'),
('LSTM_QUALITE',  N'Prévision de la qualité au captage (LSTM)',     N'LSTM 32 unités, mêmes entrées : concurrent du GRU',                              '5.1', N'Prévoir turbidité, COT et ammonium à J+1, J+2, J+3 au captage', 'REGRESSION'),
('NBM_POLLUTION', N'Détection des pollutions (comportement normal)',N'MLP 48-24 contexte -> 7 grandeurs attendues ; score = écart robuste lissé',      '5.1', N'Détecter rejets anormaux et déversements sur les sondes', 'ANOMALIE'),
('MLP_TRACAGE',   N'Traçage de la source d''une pollution',          N'MLP 64-32 softmax sur l''empreinte observée -> 7 sources',                        '5.1', N'Identifier la source la plus probable d''une pollution détectée', 'CLASSIFICATION'),
('GRU_BLOOM',     N'Prévision des efflorescences algales',          N'GRU 24 unités sur 21 jours -> chlorophylle a à J+7',                              '5.1', N'Anticiper l''eutrophisation de la retenue', 'REGRESSION'),
('MLP_ECOLI',     N'Risque de contamination fécale',                N'MLP 32-16 sigmoïde, seuil F2',                                                    '5.1', N'Estimer le risque E. coli avant le résultat du laboratoire', 'CLASSIFICATION'),
('MLP_PROCEDE',   N'Modèle de procédé et dosage adaptatif',         N'MLP 64-64 eau brute + doses -> 5 sorties ; optimisation sous contraintes',        '5.2', N'Prédire l''eau produite et recommander les doses au moindre coût', 'OPTIMISATION'),
('AE_MAINTENANCE',N'Maintenance prédictive des équipements',        N'Autoencodeur 28-12-4-12-28 sur 7 jours x 4 capteurs',                            '5.2', N'Détecter la dégradation des pompes avant la panne', 'ANOMALIE');

PRINT N'02 — Données de référence chargées.';
GO

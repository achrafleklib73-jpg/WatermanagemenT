/* =====================================================================================
   SIGIE-Q — Fichier 04 : vues
   Lecture métier des données : sondes nettoyées, résultats d'analyses, conformité, production,
   comparaison des dosages, état des équipements, traçabilité, performance de la détection et des modèles.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE QualiteEau;
GO

/* ---------------------------------------------------------------- 5.1 Surveillance */
/* Sondes : une valeur manquante est remplacée par la dernière valeur connue des 3 jours précédents
   (IGNORE NULLS, SQL Server 2022+). Les lignes douteuses restent visibles, avec leur statut. */
CREATE OR ALTER VIEW mesure.v_Sonde_Nettoyee
AS
SELECT s.id_point, p.code AS point, p.type_point, p.pk_km, s.date_mesure, s.statut_donnee,
       COALESCE(s.temperature_c,     LAST_VALUE(s.temperature_c)     IGNORE NULLS OVER w) AS temperature_c,
       COALESCE(s.ph,                LAST_VALUE(s.ph)                IGNORE NULLS OVER w) AS ph,
       COALESCE(s.conductivite_us,   LAST_VALUE(s.conductivite_us)   IGNORE NULLS OVER w) AS conductivite_us,
       COALESCE(s.turbidite_ntu,     LAST_VALUE(s.turbidite_ntu)     IGNORE NULLS OVER w) AS turbidite_ntu,
       COALESCE(s.oxygene_mg_l,      LAST_VALUE(s.oxygene_mg_l)      IGNORE NULLS OVER w) AS oxygene_mg_l,
       COALESCE(s.nitrates_mg_l,     LAST_VALUE(s.nitrates_mg_l)     IGNORE NULLS OVER w) AS nitrates_mg_l,
       COALESCE(s.ammonium_mg_l,     LAST_VALUE(s.ammonium_mg_l)     IGNORE NULLS OVER w) AS ammonium_mg_l,
       COALESCE(s.cot_mg_l,          LAST_VALUE(s.cot_mg_l)          IGNORE NULLS OVER w) AS cot_mg_l,
       COALESCE(s.chlorophylle_ug_l, LAST_VALUE(s.chlorophylle_ug_l) IGNORE NULLS OVER w) AS chlorophylle_ug_l,
       COALESCE(s.phycocyanine_ug_l, LAST_VALUE(s.phycocyanine_ug_l) IGNORE NULLS OVER w) AS phycocyanine_ug_l,
       IIF(s.turbidite_ntu IS NULL OR s.conductivite_us IS NULL OR s.ammonium_mg_l IS NULL OR s.oxygene_mg_l IS NULL, 1, 0) AS impute
FROM mesure.Mesure_Sonde s
JOIN terrain.Point_Surveillance p ON p.id_point = s.id_point
WINDOW w AS (PARTITION BY s.id_point ORDER BY s.date_mesure ROWS BETWEEN 3 PRECEDING AND CURRENT ROW);
GO

-- Résultats de laboratoire en format long, avec norme applicable et classe.
CREATE OR ALTER VIEW mesure.v_Resultats
AS
SELECT pr.id_prelevement, pr.date_prelevement, pr.date_resultat, pr.laboratoire, pr.statut,
       pt.id_point, pt.code AS point, pt.type_point, terrain.fn_UsagePoint(pt.type_point) AS usage,
       pq.id_parametre, pq.code AS parametre, pq.nom AS nom_parametre, pq.famille, pq.unite,
       r.valeur, r.sous_lq, r.est_conforme, r.classe_qualite,
       n.valeur_min AS norme_min, n.valeur_max AS norme_max
FROM mesure.Resultat_Analyse r
JOIN mesure.Prelevement pr ON pr.id_prelevement = r.id_prelevement
JOIN terrain.Point_Surveillance pt ON pt.id_point = pr.id_point
JOIN ref.Parametre_Qualite pq ON pq.id_parametre = r.id_parametre
LEFT JOIN ref.Norme n ON n.id_parametre = r.id_parametre AND n.usage = terrain.fn_UsagePoint(pt.type_point);
GO

-- Conformité mensuelle par type de point et famille de paramètres.
CREATE OR ALTER VIEW mesure.v_Conformite_Mensuelle
AS
SELECT DATEFROMPARTS(YEAR(date_prelevement), MONTH(date_prelevement), 1) AS mois,
       type_point, usage, famille,
       COUNT(*) AS nb_analyses,
       SUM(IIF(est_conforme = 0, 1, 0)) AS nb_non_conformes,
       CAST(100.0 * SUM(IIF(est_conforme = 1, 1, 0)) / COUNT(*) AS DECIMAL(5,1)) AS taux_conformite_pct
FROM mesure.v_Resultats
GROUP BY DATEFROMPARTS(YEAR(date_prelevement), MONTH(date_prelevement), 1), type_point, usage, famille;
GO

/* Vue indexée : nombre d'analyses et de non-conformités par point et paramètre, maintenu par le moteur.
   Le tableau de bord lit ces compteurs sans parcourir les dizaines de milliers de résultats. */
CREATE OR ALTER VIEW mesure.v_Compteur_Conformite
WITH SCHEMABINDING
AS
SELECT p.id_point, r.id_parametre,
       COUNT_BIG(*) AS nb_analyses,
       SUM(CAST(1 - CAST(r.est_conforme AS INT) AS BIGINT)) AS nb_non_conformes
FROM mesure.Resultat_Analyse r
JOIN mesure.Prelevement p ON p.id_prelevement = r.id_prelevement
GROUP BY p.id_point, r.id_parametre;
GO
CREATE UNIQUE CLUSTERED INDEX UX_Compteur_Conformite ON mesure.v_Compteur_Conformite (id_point, id_parametre);
GO

-- Dernier état connu de chaque point : sonde du jour, dernière classe de laboratoire, alertes ouvertes.
CREATE OR ALTER VIEW terrain.v_Etat_Points
AS
SELECT p.id_point, p.code, p.nom, p.type_point, p.pk_km, p.latitude, p.longitude, p.sonde_continue,
       s.date_mesure AS derniere_mesure, s.turbidite_ntu, s.conductivite_us, s.oxygene_mg_l, s.ammonium_mg_l,
       s.nitrates_mg_l, s.cot_mg_l, s.chlorophylle_ug_l,
       lab.date_prelevement AS dernier_prelevement, lab.classe_max AS classe_labo, lab.nb_non_conformes,
       COALESCE(al.nb_alertes, 0) AS alertes_ouvertes, al.niveau_max
FROM terrain.Point_Surveillance p
OUTER APPLY (SELECT TOP (1) * FROM mesure.v_Sonde_Nettoyee v WHERE v.id_point = p.id_point ORDER BY v.date_mesure DESC) s
OUTER APPLY (SELECT TOP (1) pr.date_prelevement, MAX(r.classe_qualite) AS classe_max, SUM(IIF(r.est_conforme = 0, 1, 0)) AS nb_non_conformes
             FROM mesure.Prelevement pr JOIN mesure.Resultat_Analyse r ON r.id_prelevement = pr.id_prelevement
             WHERE pr.id_point = p.id_point AND pr.statut = 'VALIDE'
             GROUP BY pr.date_prelevement ORDER BY pr.date_prelevement DESC) lab
OUTER APPLY (SELECT COUNT(*) AS nb_alertes,
                    MAX(CASE niveau WHEN 'Critique' THEN 3 WHEN 'Attention' THEN 2 ELSE 1 END) AS niveau_max
             FROM pilotage.Alerte a WHERE a.id_point = p.id_point AND a.traitee = 0) al
WHERE p.actif = 1;
GO

/* ---------------------------------------------------------------- 5.2 Traitement */
-- Bilan journalier de production : volumes, coûts, énergie, conformité aux objectifs internes.
CREATE OR ALTER VIEW traitement.v_Bilan_Production
AS
SELECT e.id_station, st.code AS station, e.date_exploitation, e.mode_pilotage, e.volume_produit_m3,
       e.turbidite_brute, e.cot_brut, e.ammonium_brut, e.nitrates_brut, e.pesticides_brut_ug_l, e.phycocyanine_brute,
       e.dose_coagulant_mg_l, e.dose_cap_mg_l, e.dose_chlore_mg_l, e.taux_denitratation_pct,
       e.turbidite_traitee, e.chlore_residuel_mg_l, e.thm_ug_l, e.aluminium_ug_l, e.nitrates_traite, e.pesticides_traite_ug_l, e.ecoli_traite,
       e.energie_kwh, e.cout_reactifs_dh,
       CAST(e.energie_kwh * 1.0 / NULLIF(e.volume_produit_m3, 0) AS DECIMAL(6,3)) AS kwh_par_m3,
       CAST((e.cout_reactifs_dh + e.energie_kwh * ref.fn_Parametre('PRIX_KWH_DH')) / NULLIF(e.volume_produit_m3, 0) AS DECIMAL(8,4)) AS cout_dh_m3,
       v.nb_violations, v.detail AS violations,
       l.conforme AS lot_conforme, l.motif_non_conformite
FROM traitement.Exploitation e
JOIN traitement.Station st ON st.id_station = e.id_station
LEFT JOIN traitement.Lot_Production l ON l.id_station = e.id_station AND l.date_production = e.date_exploitation
CROSS APPLY traitement.fn_Violations(e.turbidite_traitee, e.chlore_residuel_mg_l, e.thm_ug_l, e.aluminium_ug_l,
                                     e.nitrates_traite, e.pesticides_traite_ug_l) v;
GO

/* Comparaison opérateur / recommandation : les doses recommandées sont rejouées dans le jumeau
   numérique avec l'eau brute RÉELLE du jour, puis comparées à ce qu'a obtenu l'opérateur. */
CREATE OR ALTER VIEW traitement.v_Comparaison_Dosage
AS
SELECT r.id_recommandation, r.id_station, st.code AS station, r.date_cible, r.origine, r.statut,
       e.dose_coagulant_mg_l AS coag_operateur, r.dose_coagulant_mg_l AS coag_reco,
       e.dose_cap_mg_l       AS cap_operateur,  r.dose_cap_mg_l       AS cap_reco,
       e.dose_chlore_mg_l    AS chlore_operateur, r.dose_chlore_mg_l  AS chlore_reco,
       e.taux_denitratation_pct AS denit_operateur, r.taux_denitratation_pct AS denit_reco,
       op.cout_dh_m3 AS cout_operateur_dh_m3, sim.cout_dh_m3 AS cout_reco_dh_m3,
       CAST(100 * (op.cout_dh_m3 - sim.cout_dh_m3) / NULLIF(op.cout_dh_m3, 0) AS DECIMAL(6,2)) AS gain_pct,
       vo.nb_violations AS violations_operateur, vr.nb_violations AS violations_reco,
       sim.turbidite_traitee AS turbidite_reco, sim.chlore_residuel AS chlore_res_reco, sim.thm AS thm_reco,
       r.turbidite_prevue, r.thm_prevu, r.chlore_residuel_prevu
FROM traitement.Recommandation_Dosage r
JOIN traitement.Station st ON st.id_station = r.id_station
JOIN traitement.Exploitation e ON e.id_station = r.id_station AND e.date_exploitation = r.date_cible
CROSS APPLY traitement.fn_ModeleProcede(e.turbidite_brute, e.cot_brut, e.ammonium_brut, e.temperature_c, e.pesticides_brut_ug_l, e.nitrates_brut,
                                        r.dose_coagulant_mg_l, r.dose_cap_mg_l, r.dose_chlore_mg_l, r.taux_denitratation_pct) sim
CROSS APPLY traitement.fn_ModeleProcede(e.turbidite_brute, e.cot_brut, e.ammonium_brut, e.temperature_c, e.pesticides_brut_ug_l, e.nitrates_brut,
                                        e.dose_coagulant_mg_l, e.dose_cap_mg_l, e.dose_chlore_mg_l, e.taux_denitratation_pct) op
CROSS APPLY traitement.fn_Violations(sim.turbidite_traitee, sim.chlore_residuel, sim.thm, sim.aluminium, sim.nitrates_traite, sim.pesticides_traite) vr
CROSS APPLY traitement.fn_Violations(op.turbidite_traitee, op.chlore_residuel, op.thm, op.aluminium, op.nitrates_traite, op.pesticides_traite) vo;
GO

-- État des équipements : moyenne et tendance de la vibration sur 14 jours, dernier score d'anomalie.
CREATE OR ALTER VIEW traitement.v_Etat_Equipements
AS
WITH fen AS (
    SELECT m.id_equipement, m.date_mesure, m.vibration_mm_s, m.temperature_palier_c, m.perte_charge_m,
           DATEDIFF(DAY, m.date_mesure, MAX(m.date_mesure) OVER (PARTITION BY m.id_equipement)) AS age_j
    FROM traitement.Mesure_Equipement m
), stats AS (
    SELECT id_equipement,
           MAX(date_mesure) AS derniere_mesure,
           AVG(IIF(age_j < 3, vibration_mm_s, NULL)) AS vibration_3j,
           AVG(IIF(age_j BETWEEN 7 AND 13, vibration_mm_s, NULL)) AS vibration_s_1,
           AVG(IIF(age_j < 3, temperature_palier_c, NULL)) AS temperature_3j,
           MAX(IIF(age_j = 0, perte_charge_m, NULL)) AS perte_charge
    FROM fen WHERE age_j < 14
    GROUP BY id_equipement
)
SELECT eq.id_equipement, eq.code, eq.nom, eq.type_equipement, st.code AS station, eq.seuil_vibration_mm_s,
       s.derniere_mesure,
       CAST(s.vibration_3j AS DECIMAL(5,2)) AS vibration_3j,
       CAST(s.vibration_3j - s.vibration_s_1 AS DECIMAL(5,2)) AS tendance_vibration,
       CAST(s.temperature_3j AS DECIMAL(5,1)) AS temperature_palier,
       s.perte_charge,
       sc.score AS score_ia, sc.seuil AS seuil_ia, sc.est_anomalie, sc.date_score,
       (SELECT MAX(date_panne) FROM traitement.Panne pa WHERE pa.id_equipement = eq.id_equipement) AS derniere_panne,
       CASE WHEN sc.est_anomalie = 1 OR s.vibration_3j > eq.seuil_vibration_mm_s THEN 'A_SURVEILLER'
            WHEN s.perte_charge > ref.fn_Parametre('SEUIL_PERTE_CHARGE_M') THEN 'LAVAGE_REQUIS'
            ELSE 'NORMAL' END AS etat
FROM traitement.Equipement eq
JOIN traitement.Station st ON st.id_station = eq.id_station
LEFT JOIN stats s ON s.id_equipement = eq.id_equipement
OUTER APPLY (SELECT TOP (1) score, seuil, est_anomalie, date_score FROM ia.Score_Anomalie a
             WHERE a.type_objet = 'EQUIPEMENT' AND a.id_objet = eq.id_equipement ORDER BY a.date_score DESC, a.id_score DESC) sc;
GO

/* ---------------------------------------------------------------- Réseau et traçabilité */
-- Qualité par secteur : chlore mesuré au robinet comparé au chlore attendu après séjour.
CREATE OR ALTER VIEW reseau.v_Qualite_Secteur
AS
SELECT m.id_secteur, se.code AS secteur, se.nom, r.code AS reservoir, m.date_mesure,
       m.chlore_residuel_mg_l, m.turbidite_ntu, m.plaintes_gout_odeur,
       CAST(SUM(a.part_pct * reseau.fn_ChloreApresSejour(e.chlore_residuel_mg_l, r.temps_sejour_h + 6, e.temperature_c))
            / SUM(a.part_pct) AS DECIMAL(4,2)) AS chlore_attendu
FROM reseau.Mesure_Reseau m
JOIN reseau.Secteur se ON se.id_secteur = m.id_secteur
JOIN reseau.Reservoir r ON r.id_reservoir = se.id_reservoir
JOIN reseau.Alimentation a ON a.id_reservoir = r.id_reservoir
JOIN traitement.Exploitation e ON e.id_station = a.id_station AND e.date_exploitation = DATEADD(DAY, -1, m.date_mesure)
GROUP BY m.id_secteur, se.code, se.nom, r.code, m.date_mesure, m.chlore_residuel_mg_l, m.turbidite_ntu, m.plaintes_gout_odeur;
GO

/* ---------------------------------------------------------------- Pilotage */
CREATE OR ALTER VIEW pilotage.v_Alertes_Actives
AS
SELECT a.id_alerte, a.date_alerte, a.horodatage, a.categorie, a.niveau, a.origine, a.message,
       p.code AS point, st.code AS station, eq.code AS equipement,
       CASE a.niveau WHEN 'Critique' THEN 3 WHEN 'Attention' THEN 2 ELSE 1 END AS gravite
FROM pilotage.Alerte a
LEFT JOIN terrain.Point_Surveillance p ON p.id_point = a.id_point
LEFT JOIN traitement.Station st ON st.id_station = a.id_station
LEFT JOIN traitement.Equipement eq ON eq.id_equipement = a.id_equipement
WHERE a.traitee = 0;
GO

-- Incidents de pollution avec la source présumée et, pour l'évaluation, l'événement réel associé.
CREATE OR ALTER VIEW pilotage.v_Incidents
AS
SELECT i.id_incident, i.date_detection, p.code AS point, p.pk_km, i.origine_detection, i.score, i.statut,
       sp.code AS source_presumee, i.methode_tracage, i.confiance,
       ev.id_evenement, sr.code AS source_reelle, ev.type_evenement, ev.date_debut AS debut_evenement,
       DATEDIFF(DAY, ev.date_debut, i.date_detection) AS delai_detection_j,
       IIF(ev.id_evenement IS NULL, NULL, IIF(i.id_source_presumee = ev.id_source, 1, 0)) AS tracage_correct,
       i.signature_observee
FROM pilotage.Incident i
JOIN terrain.Point_Surveillance p ON p.id_point = i.id_point_detection
LEFT JOIN terrain.Source_Pollution sp ON sp.id_source = i.id_source_presumee
LEFT JOIN mesure.Evenement_Simule ev ON ev.id_evenement = i.id_evenement_reel
LEFT JOIN terrain.Source_Pollution sr ON sr.id_source = ev.id_source;
GO

-- Performance de la détection sur les événements simulés (vérité terrain connue).
CREATE OR ALTER VIEW pilotage.v_Performance_Detection
AS
WITH ev AS (
    SELECT e.id_evenement,
           MIN(i.date_detection) AS premiere_detection,
           MAX(IIF(i.id_source_presumee = e.id_source, 1, 0)) AS source_trouvee
    FROM mesure.Evenement_Simule e
    LEFT JOIN pilotage.Incident i ON i.id_evenement_reel = e.id_evenement
    GROUP BY e.id_evenement, e.id_source
)
SELECT (SELECT COUNT(*) FROM mesure.Evenement_Simule) AS nb_evenements,
       (SELECT COUNT(*) FROM ev WHERE premiere_detection IS NOT NULL) AS nb_evenements_detectes,
       CAST(100.0 * (SELECT COUNT(*) FROM ev WHERE premiere_detection IS NOT NULL) / NULLIF((SELECT COUNT(*) FROM mesure.Evenement_Simule), 0) AS DECIMAL(5,1)) AS rappel_pct,
       (SELECT COUNT(*) FROM pilotage.Incident) AS nb_incidents,
       CAST(100.0 * (SELECT COUNT(*) FROM pilotage.Incident WHERE id_evenement_reel IS NOT NULL) / NULLIF((SELECT COUNT(*) FROM pilotage.Incident), 0) AS DECIMAL(5,1)) AS precision_pct,
       CAST((SELECT AVG(CAST(DATEDIFF(DAY, e.date_debut, v.premiere_detection) AS FLOAT))
             FROM ev v JOIN mesure.Evenement_Simule e ON e.id_evenement = v.id_evenement WHERE v.premiere_detection IS NOT NULL) AS DECIMAL(4,1)) AS delai_moyen_j,
       CAST(100.0 * (SELECT SUM(source_trouvee) FROM ev WHERE premiere_detection IS NOT NULL)
            / NULLIF((SELECT COUNT(*) FROM ev WHERE premiere_detection IS NOT NULL), 0) AS DECIMAL(5,1)) AS tracage_correct_pct;
GO

/* ---------------------------------------------------------------- Intelligence artificielle */
-- Dernier entraînement de chaque modèle avec ses métriques principales (JSON).
CREATE OR ALTER VIEW ia.v_Performance_Modeles
AS
SELECT m.code, m.nom, m.sous_partie, m.type_probleme, m.architecture,
       e.id_entrainement, e.date_entrainement, e.duree_s, e.nb_epoques, e.nb_app, e.nb_test, e.en_production,
       JSON_VALUE(e.metriques, '$.metrique_principale') AS metrique,
       TRY_CAST(JSON_VALUE(e.metriques, '$.valeur_modele') AS FLOAT) AS valeur_modele,
       JSON_VALUE(e.metriques, '$.reference') AS reference,
       TRY_CAST(JSON_VALUE(e.metriques, '$.valeur_reference') AS FLOAT) AS valeur_reference,
       JSON_VALUE(e.metriques, '$.verdict') AS verdict,
       e.metriques
FROM ia.Modele m
OUTER APPLY (SELECT TOP (1) * FROM ia.Entrainement x WHERE x.id_modele = m.id_modele ORDER BY x.date_entrainement DESC, x.id_entrainement DESC) e;
GO

-- Prévisions confrontées aux mesures observées a posteriori.
CREATE OR ALTER VIEW ia.v_Erreur_Previsions
AS
SELECT pv.id_prevision, pv.id_entrainement, m.code AS modele, pv.type_prevision, pv.id_point, pv.date_generation,
       pv.date_cible, pv.horizon_j, pv.valeur AS prevu, pv.borne_basse, pv.borne_haute,
       CASE pv.type_prevision WHEN 'TURBIDITE_CAPTAGE'    THEN s.turbidite_ntu
                              WHEN 'COT_CAPTAGE'          THEN s.cot_mg_l
                              WHEN 'AMMONIUM_CAPTAGE'     THEN s.ammonium_mg_l
                              WHEN 'CHLOROPHYLLE_RETENUE' THEN s.chlorophylle_ug_l END AS observe
FROM ia.Prevision pv
JOIN ia.Entrainement e ON e.id_entrainement = pv.id_entrainement
JOIN ia.Modele m ON m.id_modele = e.id_modele
LEFT JOIN mesure.Mesure_Sonde s ON s.id_point = pv.id_point AND s.date_mesure = pv.date_cible
WHERE pv.type_prevision <> 'RISQUE_ECOLI';
GO

PRINT N'04 — Vues créées.';
GO

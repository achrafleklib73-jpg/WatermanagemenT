/* =====================================================================================
   SIGIE — Fichier 04 : vues (tableau de bord, analyse, IA)
   Notions : vues de synthèse, VUE INDEXÉE (SCHEMABINDING + index cluster unique),
             JSON_VALUE sur les métriques des modèles, fonctions de fenêtre.
   ===================================================================================== */
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
USE GestionEau;
GO

/* ---------- Ressources ---------- */
CREATE OR ALTER VIEW hydro.vw_EtatBarrages
AS
SELECT b.id_barrage, b.nom AS barrage, r.nom AS region, b.oued,
       b.capacite_mm3,
       CAST(b.volume_actuel_mm3 AS DECIMAL(10,2)) AS volume_actuel_mm3,
       b.taux_pct,
       hydro.fn_EtatBarrage(b.id_barrage)     AS etat,
       hydro.fn_JoursAutonomie(b.id_barrage)  AS jours_autonomie_sans_pluie,
       m.derniere_mesure,
       CAST(m.apport_30j AS DECIMAL(10,2))    AS apports_30j_mm3,
       CAST(m.sorties_30j AS DECIMAL(10,2))   AS sorties_30j_mm3
FROM hydro.Barrage b
JOIN ref.Region r ON r.id_region = b.id_region
OUTER APPLY (SELECT MAX(date_mesure) AS derniere_mesure, SUM(apport_mm3) AS apport_30j,
                    SUM(lacher_mm3 + evaporation_mm3) AS sorties_30j
             FROM (SELECT TOP (30) * FROM hydro.Mesure_Barrage mb
                   WHERE mb.id_barrage = b.id_barrage ORDER BY date_mesure DESC) t) m;
GO

CREATE OR ALTER VIEW hydro.vw_EtatNappes
AS
SELECT n.id_nappe, n.nom AS nappe, r.nom AS region,
       n.profondeur_actuelle_m, n.profondeur_critique_m,
       CAST(n.profondeur_critique_m - n.profondeur_actuelle_m AS DECIMAL(7,2)) AS marge_m,
       hydro.fn_TendanceNappe(n.id_nappe, d.derniere, 365) AS tendance_m_par_an,
       CASE WHEN hydro.fn_TendanceNappe(n.id_nappe, d.derniere, 365) > 0
            THEN CAST((n.profondeur_critique_m - n.profondeur_actuelle_m)
                      / NULLIF(hydro.fn_TendanceNappe(n.id_nappe, d.derniere, 365), 0) AS DECIMAL(8,1)) END AS annees_avant_seuil,
       CASE WHEN n.profondeur_actuelle_m >= n.profondeur_critique_m THEN 'CRITIQUE'
            WHEN hydro.fn_TendanceNappe(n.id_nappe, d.derniere, 365) >= ref.fn_Param('NAPPE_BAISSE_ALERTE_M_AN') THEN 'SUREXPLOITEE'
            ELSE 'STABLE' END AS etat,
       d.derniere AS derniere_mesure
FROM hydro.Nappe n
JOIN ref.Region r ON r.id_region = n.id_region
OUTER APPLY (SELECT MAX(date_mesure) AS derniere FROM hydro.Mesure_Nappe WHERE id_nappe = n.id_nappe) d;
GO

/* ---------- Distribution ---------- */
CREATE OR ALTER VIEW distrib.vw_ConsommationJournaliere
AS
SELECT z.id_zone, z.nom AS zone, z.type_zone, r.nom AS region, c.date_conso, c.volume_m3,
       CAST(z.besoin_ref_m3_jour * z.coef_restriction AS DECIMAL(14,2)) AS quota_m3,
       CAST((c.volume_m3 - z.besoin_ref_m3_jour * z.coef_restriction) * 100.0
            / NULLIF(z.besoin_ref_m3_jour * z.coef_restriction, 0) AS DECIMAL(7,1)) AS ecart_quota_pct,
       CAST(c.volume_m3 * 1000.0 / NULLIF(z.population, 0) AS DECIMAL(8,1)) AS litres_par_habitant
FROM distrib.Consommation_Quotidienne c
JOIN distrib.Zone_Consommation z ON z.id_zone = c.id_zone
JOIN ref.Region r ON r.id_region = z.id_region;
GO

-- Performance des secteurs sur les 30 derniers jours : rendement, eau non facturée, débit de nuit
CREATE OR ALTER VIEW distrib.vw_PerformanceSecteurs
AS
WITH bornes AS (SELECT MAX(date_mesure) AS fin FROM distrib.Mesure_Secteur),
agg AS (
    SELECT m.id_secteur,
           SUM(m.volume_injecte_m3) AS injecte, SUM(m.volume_facture_m3) AS facture,
           AVG(m.debit_nocturne_min_m3h) AS mnf_moy, AVG(m.pression_moy_bar) AS pression_moy
    FROM distrib.Mesure_Secteur m CROSS JOIN bornes b
    WHERE m.date_mesure > DATEADD(DAY, -30, b.fin) AND m.date_mesure <= b.fin
    GROUP BY m.id_secteur)
SELECT s.id_secteur, s.code, s.nom AS secteur, z.nom AS zone, r.nom AS region, s.longueur_reseau_km,
       CAST(a.facture * 100.0 / NULLIF(a.injecte, 0) AS DECIMAL(5,2))                      AS rendement_pct,
       CAST(a.injecte - a.facture AS DECIMAL(14,0))                                          AS eau_non_facturee_m3,
       CAST((a.injecte - a.facture) * ref.fn_Param('COUT_PRODUCTION_M3_DH') AS DECIMAL(14,0)) AS perte_valorisee_dh,
       CAST((a.injecte - a.facture) / 30.0 / s.longueur_reseau_km AS DECIMAL(8,2))           AS pertes_m3_km_jour,
       CAST(a.mnf_moy AS DECIMAL(8,2)) AS debit_nuit_moy_m3h, s.mnf_ref_m3h,
       CAST((a.mnf_moy - s.mnf_ref_m3h) * 100.0 / s.mnf_ref_m3h AS DECIMAL(6,1))              AS ecart_debit_nuit_pct,
       CAST(a.pression_moy AS DECIMAL(4,2)) AS pression_moy_bar,
       (SELECT COUNT(*) FROM pilotage.Intervention i
        WHERE i.id_secteur = s.id_secteur AND i.type_intervention = 'FUITE' AND i.statut <> 'Cloturee') AS fuites_en_cours
FROM distrib.Secteur_Reseau s
JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
JOIN ref.Region r ON r.id_region = z.id_region
LEFT JOIN agg a ON a.id_secteur = s.id_secteur;
GO

-- VUE INDEXÉE : consommation mensuelle pré-agrégée (maintenue automatiquement par SQL Server)
CREATE OR ALTER VIEW distrib.vw_ConsoMensuelle
WITH SCHEMABINDING
AS
SELECT c.id_zone, YEAR(c.date_conso) AS annee, MONTH(c.date_conso) AS mois,
       SUM(c.volume_m3) AS total_m3, COUNT_BIG(*) AS nb_jours
FROM distrib.Consommation_Quotidienne c
GROUP BY c.id_zone, YEAR(c.date_conso), MONTH(c.date_conso);
GO
CREATE UNIQUE CLUSTERED INDEX IXV_ConsoMensuelle ON distrib.vw_ConsoMensuelle (id_zone, annee, mois);
GO

CREATE OR ALTER VIEW distrib.vw_FacturationMensuelle
AS
SELECT f.periode, s.code AS secteur, a.type_abonne,
       COUNT(*) AS nb_factures,
       SUM(f.conso_m3) AS volume_m3,
       SUM(f.montant_dh) AS chiffre_affaires_dh,
       CAST(SUM(f.montant_dh) / NULLIF(SUM(f.conso_m3), 0) AS DECIMAL(6,2)) AS prix_moyen_m3_dh,
       CAST(AVG(f.conso_m3) AS DECIMAL(8,2)) AS conso_moyenne_m3,
       SUM(CASE WHEN f.statut = 'Impayee' THEN f.montant_dh ELSE 0 END) AS impayes_dh
FROM distrib.Facture f
JOIN distrib.Abonne a ON a.id_abonne = f.id_abonne
JOIN distrib.Secteur_Reseau s ON s.id_secteur = a.id_secteur
GROUP BY f.periode, s.code, a.type_abonne;
GO

/* ---------- Qualité et assainissement ---------- */
CREATE OR ALTER VIEW qualite.vw_ConformiteQualite
AS
WITH b AS (SELECT MAX(date_prelevement) AS fin FROM qualite.Analyse)
SELECT p.id_point, p.code, p.nom AS point_controle, p.type_point, r.nom AS region,
       COUNT(a.id_analyse) AS nb_analyses_30j,
       SUM(CASE WHEN a.statut = 'CONFORME' THEN 1 ELSE 0 END)     AS nb_conformes,
       SUM(CASE WHEN a.statut = 'NON_CONFORME' THEN 1 ELSE 0 END) AS nb_non_conformes,
       SUM(CASE WHEN a.statut = 'EN_ATTENTE_LABO' THEN 1 ELSE 0 END) AS nb_en_attente,
       CAST(SUM(CASE WHEN a.statut = 'CONFORME' THEN 1 ELSE 0 END) * 100.0
            / NULLIF(SUM(CASE WHEN a.statut <> 'EN_ATTENTE_LABO' THEN 1 ELSE 0 END), 0) AS DECIMAL(5,1)) AS taux_conformite_pct,
       CAST(AVG(a.turbidite_ntu) AS DECIMAL(6,2)) AS turbidite_moy_ntu,
       CAST(AVG(a.chlore_mgl) AS DECIMAL(5,2))    AS chlore_moy_mgl,
       CAST(AVG(a.nitrates_mgl) AS DECIMAL(6,2))  AS nitrates_moy_mgl
FROM qualite.Point_Controle p
JOIN ref.Region r ON r.id_region = p.id_region
CROSS JOIN b
LEFT JOIN qualite.Analyse a ON a.id_point = p.id_point
     AND a.date_prelevement > DATEADD(DAY, -30, b.fin) AND a.date_prelevement <= b.fin
GROUP BY p.id_point, p.code, p.nom, p.type_point, r.nom;
GO

CREATE OR ALTER VIEW assain.vw_ReutilisationEauxUsees
AS
WITH b AS (SELECT MAX(date_traitement) AS fin FROM assain.Traitement_STEP)
SELECT s.id_step, s.nom AS station, z.nom AS zone, s.niveau_traitement, s.usage_reutilisation, s.capacite_m3_jour,
       CAST(AVG(t.volume_entrant_m3) * 100.0 / s.capacite_m3_jour AS DECIMAL(5,1))            AS taux_charge_pct,
       CAST(SUM(t.volume_reutilise_m3) * 100.0 / NULLIF(SUM(t.volume_traite_m3), 0) AS DECIMAL(5,1)) AS taux_reutilisation_pct,
       CAST(SUM(t.volume_reutilise_m3) AS DECIMAL(14,0))                                       AS volume_reutilise_30j_m3,
       CAST(SUM(t.volume_entrant_m3 - t.volume_traite_m3) AS DECIMAL(14,0))                    AS volume_non_traite_30j_m3,
       CAST(AVG(t.dbo5_sortie_mgl) AS DECIMAL(6,1))                                            AS dbo5_moy_mgl
FROM assain.Station_Epuration s
JOIN distrib.Zone_Consommation z ON z.id_zone = s.id_zone
CROSS JOIN b
LEFT JOIN assain.Traitement_STEP t ON t.id_step = s.id_step
     AND t.date_traitement > DATEADD(DAY, -30, b.fin) AND t.date_traitement <= b.fin
GROUP BY s.id_step, s.nom, z.nom, s.niveau_traitement, s.usage_reutilisation, s.capacite_m3_jour;
GO

/* ---------- Pilotage ---------- */
CREATE OR ALTER VIEW pilotage.vw_AlertesActives
AS
SELECT a.id_alerte, a.date_concernee, a.categorie, a.niveau,
       r.nom AS region, b.nom AS barrage, z.nom AS zone, s.code AS secteur, n.nom AS nappe, p.code AS point_controle,
       a.message, a.date_alerte
FROM pilotage.Alerte a
LEFT JOIN ref.Region r                 ON r.id_region  = a.id_region
LEFT JOIN hydro.Barrage b              ON b.id_barrage = a.id_barrage
LEFT JOIN distrib.Zone_Consommation z  ON z.id_zone    = a.id_zone
LEFT JOIN distrib.Secteur_Reseau s     ON s.id_secteur = a.id_secteur
LEFT JOIN hydro.Nappe n                ON n.id_nappe   = a.id_nappe
LEFT JOIN qualite.Point_Controle p     ON p.id_point   = a.id_point
WHERE a.traitee = 0;
GO

CREATE OR ALTER VIEW pilotage.vw_InterventionsOuvertes
AS
SELECT i.id_intervention, i.type_intervention, i.priorite, i.statut, r.nom AS region,
       s.code AS secteur, p.code AS point_controle, i.description, i.volume_perdu_estime_m3,
       i.date_ouverture, DATEDIFF(HOUR, i.date_ouverture, SYSDATETIME()) AS age_heures
FROM pilotage.Intervention i
JOIN ref.Region r ON r.id_region = i.id_region
LEFT JOIN distrib.Secteur_Reseau s ON s.id_secteur = i.id_secteur
LEFT JOIN qualite.Point_Controle p ON p.id_point = i.id_point
WHERE i.statut <> 'Cloturee';
GO

-- Indicateurs nationaux en une ligne (alimente le bandeau du tableau de bord)
CREATE OR ALTER VIEW pilotage.vw_TableauBordNational
AS
WITH j AS (SELECT MAX(date_conso) AS jour FROM distrib.Consommation_Quotidienne
           WHERE date_conso <= (SELECT MAX(date_mesure) FROM hydro.Mesure_Barrage))
SELECT j.jour AS date_reference,
       (SELECT CAST(SUM(volume_actuel_mm3) * 100.0 / SUM(capacite_mm3) AS DECIMAL(5,2)) FROM hydro.Barrage) AS taux_remplissage_pct,
       (SELECT CAST(SUM(volume_actuel_mm3) AS DECIMAL(10,1)) FROM hydro.Barrage)                          AS reserve_barrages_mm3,
       (SELECT SUM(volume_m3) FROM distrib.Consommation_Quotidienne WHERE date_conso = j.jour)             AS consommation_jour_m3,
       (SELECT SUM(volume_m3) FROM mer.Production_Dessalement WHERE date_prod = j.jour AND statut = 'Realisee') AS dessalement_jour_m3,
       (SELECT CAST(SUM(volume_facture_m3) * 100.0 / NULLIF(SUM(volume_injecte_m3), 0) AS DECIMAL(5,2))
        FROM distrib.Mesure_Secteur WHERE date_mesure > DATEADD(DAY, -30, j.jour))                          AS rendement_reseau_30j_pct,
       (SELECT CAST(SUM(CASE WHEN statut = 'CONFORME' THEN 1 ELSE 0 END) * 100.0
                    / NULLIF(SUM(CASE WHEN statut <> 'EN_ATTENTE_LABO' THEN 1 ELSE 0 END), 0) AS DECIMAL(5,1))
        FROM qualite.Analyse WHERE date_prelevement > DATEADD(DAY, -30, j.jour))                            AS conformite_qualite_30j_pct,
       (SELECT CAST(SUM(volume_reutilise_m3) * 100.0 / NULLIF(SUM(volume_traite_m3), 0) AS DECIMAL(5,1))
        FROM assain.Traitement_STEP WHERE date_traitement > DATEADD(DAY, -30, j.jour))                      AS reutilisation_eaux_usees_pct,
       (SELECT COUNT(*) FROM pilotage.Alerte WHERE traitee = 0)                                             AS alertes_actives,
       (SELECT COUNT(*) FROM pilotage.Alerte WHERE traitee = 0 AND niveau = 'Critique')                     AS alertes_critiques,
       (SELECT COUNT(*) FROM pilotage.Intervention WHERE statut <> 'Cloturee')                               AS interventions_ouvertes
FROM j;
GO

/* ---------- Intelligence artificielle ---------- */
CREATE OR ALTER VIEW ia.vw_PerformanceModeles
AS
SELECT m.code, m.tache, m.architecture, m.type_probleme,
       e.id_entrainement, e.date_entrainement, e.duree_s, e.nb_epoques, e.nb_app, e.nb_test,
       JSON_VALUE(e.metriques, '$.metrique_principale')                    AS metrique_principale,
       TRY_CAST(JSON_VALUE(e.metriques, '$.valeur_modele')   AS FLOAT)     AS valeur_modele,
       TRY_CAST(JSON_VALUE(e.metriques, '$.valeur_reference') AS FLOAT)    AS valeur_reference,
       JSON_VALUE(e.metriques, '$.reference')                              AS reference,
       JSON_VALUE(e.metriques, '$.verdict')                                AS verdict,
       e.metriques, e.hyperparametres
FROM ia.Modele m
JOIN ia.Entrainement e ON e.id_modele = m.id_modele AND e.en_production = 1;
GO

-- Prévisions de consommation comparées au réel (quand le réel est connu)
CREATE OR ALTER VIEW ia.vw_PrevisionsVsReel
AS
SELECT p.date_cible, z.nom AS zone, m.code AS modele, p.valeur AS prevu_m3,
       c.volume_m3 AS reel_m3,
       CAST(ABS(p.valeur - c.volume_m3) * 100.0 / NULLIF(c.volume_m3, 0) AS DECIMAL(6,2)) AS erreur_pct
FROM ia.Prevision p
JOIN ia.Entrainement e ON e.id_entrainement = p.id_entrainement
JOIN ia.Modele m ON m.id_modele = e.id_modele
JOIN distrib.Zone_Consommation z ON z.id_zone = p.id_objet
LEFT JOIN distrib.Consommation_Quotidienne c ON c.id_zone = p.id_objet AND c.date_conso = p.date_cible
WHERE p.type_prevision = 'CONSOMMATION';
GO
PRINT N'04 — Vues créées (dont 1 vue indexée).';
GO

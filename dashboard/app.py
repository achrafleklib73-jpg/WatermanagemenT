"""SIGIE — tableau de bord web (Flask). Lit les vues et procédures de SQL Server en direct.

    py -3.11 dashboard\\app.py [--serveur "localhost\\SQLEXPRESS"] [--port 5000]
    puis ouvrir http://127.0.0.1:5000

Sécurité : l'API n'exécute que des requêtes en lecture et des procédures stockées, toujours
PARAMÉTRÉES (aucune concaténation de saisie utilisateur dans le SQL). Écoute en local uniquement.
"""
from __future__ import annotations

import argparse
import datetime as dt
import decimal
import sys
from pathlib import Path

from flask import Flask, jsonify, render_template, request

RACINE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(RACINE))
from ia.donnees import connexion  # noqa: E402

app = Flask(__name__)
CONFIG = {"serveur": r"localhost\SQLEXPRESS", "base": "GestionEau"}


def _valeur(v):
    if isinstance(v, decimal.Decimal):
        return float(v)
    if isinstance(v, (dt.date, dt.datetime)):
        return v.isoformat()
    return v


def requete(sql: str, *params, ensembles: bool = False, autocommit: bool = False):
    """Exécute une requête paramétrée ; renvoie une liste de dicts (ou la liste des jeux de résultats)."""
    conn = connexion(CONFIG["serveur"], CONFIG["base"], autocommit=autocommit)
    try:
        cur = conn.cursor()
        cur.execute(sql, *params)
        jeux = []
        while True:
            if cur.description:
                cols = [c[0] for c in cur.description]
                jeux.append([{c: _valeur(v) for c, v in zip(cols, r)} for r in cur.fetchall()])
            if not cur.nextset():
                break
        if not autocommit:
            conn.commit()
        return jeux if ensembles else (jeux[0] if jeux else [])
    finally:
        conn.close()


@app.get("/")
def accueil():
    return render_template("index.html")


@app.get("/api/national")
def national():
    return jsonify(requete("SELECT * FROM pilotage.vw_TableauBordNational")[0])


@app.get("/api/barrages")
def barrages():
    etat = requete("SELECT * FROM hydro.vw_EtatBarrages ORDER BY taux_pct")
    serie = requete("""SELECT b.nom AS barrage, m.date_mesure, CAST(m.volume_mm3 * 100.0 / b.capacite_mm3 AS DECIMAL(5,2)) AS taux
                       FROM hydro.Mesure_Barrage m JOIN hydro.Barrage b ON b.id_barrage = m.id_barrage
                       WHERE DATEPART(WEEKDAY, m.date_mesure) = 1 ORDER BY b.id_barrage, m.date_mesure""")
    prev = requete("""SELECT b.nom AS barrage, p.date_cible, p.valeur, p.borne_basse, p.borne_haute
                      FROM ia.Prevision p JOIN ia.Entrainement e ON e.id_entrainement = p.id_entrainement AND e.en_production = 1
                      JOIN hydro.Barrage b ON b.id_barrage = p.id_objet
                      WHERE p.type_prevision = 'APPORT_BARRAGE' AND p.date_cible = (SELECT MAX(date_cible) FROM ia.Prevision WHERE type_prevision = 'APPORT_BARRAGE')""")
    return jsonify(etat=etat, serie=serie, previsions=prev)


@app.get("/api/kpi/<code>")
def kpi(code: str):
    return jsonify(requete("""SELECT date_kpi, perimetre, valeur, unite FROM pilotage.KPI_Journalier
                              WHERE code_kpi = ? ORDER BY date_kpi, perimetre""", code))


@app.get("/api/alertes")
def alertes():
    return jsonify(alertes=requete("""SELECT TOP (40) id_alerte, date_concernee, categorie, niveau, region, message
                                      FROM pilotage.vw_AlertesActives
                                      ORDER BY CASE niveau WHEN 'Critique' THEN 1 WHEN 'Attention' THEN 2 ELSE 3 END, date_concernee DESC"""),
                   interventions=requete("""SELECT id_intervention, type_intervention, priorite, statut, region, secteur, point_controle,
                                                   description, volume_perdu_estime_m3, date_ouverture
                                            FROM pilotage.vw_InterventionsOuvertes ORDER BY priorite, id_intervention DESC"""))


@app.get("/api/consommation")
def consommation():
    serie = requete("""SELECT c.date_conso, z.type_zone, SUM(c.volume_m3) AS volume
                       FROM distrib.Consommation_Quotidienne c JOIN distrib.Zone_Consommation z ON z.id_zone = c.id_zone
                       WHERE c.date_conso > DATEADD(DAY, -120, (SELECT MAX(date_conso) FROM distrib.Consommation_Quotidienne))
                       GROUP BY c.date_conso, z.type_zone ORDER BY c.date_conso""")
    prev = requete("""SELECT z.nom AS zone, z.type_zone, p.date_cible, p.valeur, p.borne_basse, p.borne_haute,
                             (SELECT TOP (1) volume_m3 FROM distrib.Consommation_Quotidienne c WHERE c.id_zone = z.id_zone ORDER BY date_conso DESC) AS veille
                      FROM ia.Prevision p JOIN ia.Entrainement e ON e.id_entrainement = p.id_entrainement AND e.en_production = 1
                      JOIN distrib.Zone_Consommation z ON z.id_zone = p.id_objet
                      WHERE p.type_prevision = 'CONSOMMATION'
                        AND p.date_cible = (SELECT MAX(date_cible) FROM ia.Prevision WHERE type_prevision = 'CONSOMMATION')
                      ORDER BY p.valeur DESC""")
    return jsonify(serie=serie, previsions=prev)


@app.get("/api/secteurs")
def secteurs():
    perf = requete("SELECT * FROM distrib.vw_PerformanceSecteurs ORDER BY rendement_pct")
    scores = requete("""SELECT s.code, sa.date_mesure, CAST(sa.score / sa.seuil AS DECIMAL(8,3)) AS indice
                        FROM ia.Score_Anomalie sa JOIN ia.Entrainement e ON e.id_entrainement = sa.id_entrainement AND e.en_production = 1
                        JOIN distrib.Secteur_Reseau s ON s.id_secteur = sa.id_secteur
                        WHERE sa.date_mesure > DATEADD(DAY, -90, (SELECT MAX(date_mesure) FROM ia.Score_Anomalie))
                        ORDER BY s.code, sa.date_mesure""")
    return jsonify(performance=perf, scores=scores)


@app.get("/api/nappes")
def nappes():
    etat = requete("SELECT * FROM hydro.vw_EtatNappes")
    serie = requete("""SELECT n.nom AS nappe, m.date_mesure, m.profondeur_m FROM hydro.Mesure_Nappe m JOIN hydro.Nappe n ON n.id_nappe = m.id_nappe
                       WHERE DAY(m.date_mesure) = 1 ORDER BY n.id_nappe, m.date_mesure""")
    return jsonify(etat=etat, serie=serie)


@app.get("/api/qualite")
def qualite():
    conf = requete("SELECT * FROM qualite.vw_ConformiteQualite ORDER BY taux_conformite_pct")
    risques = requete("""SELECT pc.code, pc.nom, p.date_cible, CAST(p.valeur AS DECIMAL(6,4)) AS probabilite, a.statut
                         FROM ia.Prevision p JOIN ia.Entrainement e ON e.id_entrainement = p.id_entrainement AND e.en_production = 1
                         JOIN qualite.Point_Controle pc ON pc.id_point = p.id_objet
                         LEFT JOIN qualite.Analyse a ON a.id_point = p.id_objet AND a.date_prelevement = p.date_cible
                         WHERE p.type_prevision = 'RISQUE_QUALITE' ORDER BY p.valeur DESC""")
    seuil = requete("""SELECT COALESCE((SELECT TOP (1) TRY_CAST(JSON_VALUE(e.metriques, '$.seuil_decision') AS FLOAT)
                                        FROM ia.Entrainement e JOIN ia.Modele m ON m.id_modele = e.id_modele
                                        WHERE m.code = 'MLP_QUALITE' AND e.en_production = 1 ORDER BY e.id_entrainement DESC),
                                       (SELECT valeur FROM ref.Parametre WHERE cle = 'SEUIL_RISQUE_QUALITE')) AS valeur""")[0]["valeur"]
    return jsonify(conformite=conf, risques=risques, seuil=seuil)


@app.get("/api/modeles")
def modeles_ia():
    return jsonify(requete("""SELECT code, tache, architecture, type_probleme, date_entrainement, duree_s, nb_epoques, nb_app, nb_test,
                                     metrique_principale, valeur_modele, reference, valeur_reference, verdict
                              FROM ia.vw_PerformanceModeles ORDER BY code"""))


@app.get("/api/planification")
def planification():
    prev = requete("""SELECT p.date_cible, SUM(p.borne_basse) AS q10, SUM(p.valeur) AS q50, SUM(p.borne_haute) AS q90
                      FROM ia.Prevision p JOIN ia.Entrainement e ON e.id_entrainement = p.id_entrainement AND e.en_production = 1
                      WHERE p.type_prevision = 'CONSO_7J' AND p.date_cible > (SELECT MAX(date_conso) FROM distrib.Consommation_Quotidienne)
                      GROUP BY p.date_cible ORDER BY p.date_cible""")
    reel = requete("""SELECT date_conso, SUM(volume_m3) AS volume FROM distrib.Consommation_Quotidienne
                      WHERE date_conso > DATEADD(DAY, -35, (SELECT MAX(date_conso) FROM distrib.Consommation_Quotidienne))
                      GROUP BY date_conso ORDER BY date_conso""")
    spi = requete("SELECT code, region, date_calcul, spi_1_mois, spi_3_mois, classe_spi_3_mois FROM hydro.vw_IndiceSPI ORDER BY code, date_calcul")
    courbes = requete("SELECT * FROM hydro.vw_PositionCourbeGestion ORDER BY ecart_points")
    transferts = requete("""SELECT pt.date_plan, bs.nom AS source, bc.nom AS cible, pt.volume_mm3, pt.nb_jours, pt.energie_mwh, pt.statut, pt.justification
                            FROM pilotage.Plan_Transfert pt JOIN hydro.Liaison_Transfert l ON l.id_liaison = pt.id_liaison
                            JOIN hydro.Barrage bs ON bs.id_barrage = l.id_barrage_source JOIN hydro.Barrage bc ON bc.id_barrage = l.id_barrage_cible
                            WHERE pt.date_plan = (SELECT MAX(date_plan) FROM pilotage.Plan_Transfert)""")
    regions = requete("SELECT code, nom FROM ref.Region ORDER BY nom")
    return jsonify(prevision=prev, reel=reel, spi=spi, courbes=courbes, transferts=transferts, regions=regions)


@app.post("/api/plan_hebdo")
def plan_hebdo():
    p = request.get_json(force=True) or {}
    code, quantile = str(p.get("region", "SMA"))[:3], str(p.get("quantile", "Q90"))
    if quantile not in ("Q50", "Q90"):
        return jsonify(erreur="Quantile attendu : Q50 ou Q90."), 400
    try:
        jeux = requete("""SET NOCOUNT ON; DECLARE @r INT = (SELECT id_region FROM ref.Region WHERE code = ?);
                          EXEC pilotage.sp_PlanHebdomadaireDessalement @id_region = @r, @quantile = ?""", code, quantile, ensembles=True)
    except Exception as e:
        return jsonify(erreur=str(e).split("]")[-1].strip()), 500
    return jsonify(jours=jeux[0], total=jeux[1][0] if len(jeux) > 1 and jeux[1] else {})


@app.get("/api/abonnes")
def abonnes():
    suspects = requete("""SELECT TOP (60) numero_contrat, type_abonne, secteur, anomalie_probable, perte_estimee_dh, intensite, rang_priorite
                          FROM ia.vw_SuspectsCompteurs ORDER BY rang_priorite""")
    synthese = requete("""SELECT anomalie_probable, COUNT(*) AS nb, SUM(perte_estimee_dh) AS enjeu_dh
                          FROM ia.vw_SuspectsCompteurs GROUP BY anomalie_probable ORDER BY nb DESC""")
    segments = requete("""SELECT TOP (1) JSON_QUERY(e.metriques, '$.segments') AS segments, JSON_VALUE(e.metriques, '$.controles_pour_95pct_anomalies') AS controles_95
                          FROM ia.Entrainement e JOIN ia.Modele m ON m.id_modele = e.id_modele
                          WHERE m.code = 'AE_COMPTEURS' AND e.en_production = 1 ORDER BY e.id_entrainement DESC""")
    controles = requete("SELECT COUNT(*) AS n FROM pilotage.Intervention WHERE type_intervention = 'COMPTEUR' AND statut <> 'Cloturee'")[0]["n"]
    seg = segments[0] if segments else {}
    import json as _json
    return jsonify(suspects=suspects, synthese=synthese, controles_ouverts=controles,
                   segments=_json.loads(seg.get("segments") or "{}"), controles_95=seg.get("controles_95"))


@app.get("/api/bilan_iwa")
def bilan_iwa():
    return jsonify(requete("SELECT * FROM distrib.vw_BilanEauIWA ORDER BY ili DESC"))


@app.get("/api/ia/explicabilite")
def explicabilite():
    import json as _json
    lignes = requete("""SELECT m.code, JSON_QUERY(e.metriques, '$.importance_variables') AS imp
                        FROM ia.Entrainement e JOIN ia.Modele m ON m.id_modele = e.id_modele
                        WHERE e.en_production = 1 AND JSON_QUERY(e.metriques, '$.importance_variables') IS NOT NULL""")
    derive = requete("SELECT * FROM ia.vw_DeriveModeles")
    return jsonify(importance={l["code"]: _json.loads(l["imp"]) for l in lignes}, derive=derive)


@app.get("/api/agriculture")
def agriculture():
    fin = requete("SELECT MAX(date_conso) AS d FROM distrib.Consommation_Quotidienne")[0]["d"]
    besoins = requete("""DECLARE @f DATE = ?; SELECT * FROM distrib.fn_BesoinsIrrigation(DATEADD(DAY, -364, @f), @f) ORDER BY zone""", fin)
    mensuel = requete("""DECLARE @f DATE = ?;
        WITH m AS (SELECT DISTINCT TOP (12) DATEFROMPARTS(YEAR(date_jour), MONTH(date_jour), 1) AS debut FROM ref.Calendrier
                   WHERE date_jour <= @f ORDER BY debut DESC)
        SELECT m.debut, b.zone, b.besoin_brut_m3, b.distribue_m3
        FROM m CROSS APPLY distrib.fn_BesoinsIrrigation(m.debut, IIF(EOMONTH(m.debut) > @f, @f, EOMONTH(m.debut))) b
        ORDER BY b.zone, m.debut""", fin)
    energie = requete("SELECT * FROM pilotage.vw_EnergieCarbone ORDER BY co2_tonnes DESC")
    return jsonify(besoins=besoins, mensuel=mensuel, energie=energie)


@app.get("/api/mix/<code>")
def mix(code: str):
    jeux = requete("SET NOCOUNT ON; DECLARE @r INT = (SELECT id_region FROM ref.Region WHERE code = ?); EXEC pilotage.sp_OptimiserMix @id_region = @r",
                   code[:3], ensembles=True)
    return jsonify(sources=jeux[0] if jeux else [], synthese=jeux[1][0] if len(jeux) > 1 and jeux[1] else {})


@app.get("/api/ressources_avancees")
def ressources_avancees():
    envasement = requete("SELECT * FROM hydro.vw_Envasement ORDER BY annees_avant_moitie_capacite")
    crues = requete("SET NOCOUNT ON; EXEC pilotage.sp_RecommanderLachersPreventifs @afficher = 1", autocommit=True)
    return jsonify(envasement=envasement, crues=crues)


@app.get("/api/tournees")
def tournees():
    return jsonify(requete("""SELECT eq.nom AS equipe, a.ordre_passage, i.type_intervention, i.priorite, i.description, a.heures, a.valeur_dh, a.date_affectation
                              FROM pilotage.Affectation a JOIN pilotage.Equipe eq ON eq.id_equipe = a.id_equipe
                              JOIN pilotage.Intervention i ON i.id_intervention = a.id_intervention
                              WHERE a.date_affectation = (SELECT MAX(date_affectation) FROM pilotage.Affectation)
                              ORDER BY eq.nom, a.ordre_passage"""))


@app.post("/api/montecarlo")
def montecarlo():
    p = request.get_json(force=True) or {}
    try:
        tirages, jours = int(p.get("nb_tirages", 8)), int(p.get("nb_jours", 180))
        pluie, temp = float(p.get("facteur_pluie", 1.0)), float(p.get("delta_temp", 0))
    except (TypeError, ValueError):
        return jsonify(erreur="Paramètres invalides."), 400
    if not (2 <= tirages <= 20 and 30 <= jours <= 365 and 0 <= pluie <= 2 and -2 <= temp <= 5):
        return jsonify(erreur="Paramètres hors bornes (2-20 tirages, 30-365 jours)."), 400
    try:
        jeux = requete("""SET NOCOUNT ON; EXEC pilotage.sp_MonteCarloSecheresse @nom = N'Monte-Carlo (tableau de bord)', @nb_tirages = ?,
                          @nb_jours = ?, @facteur_pluie = ?, @delta_temp = ?""", tirages, jours, pluie, temp, ensembles=True, autocommit=True)
    except Exception as e:
        return jsonify(erreur=str(e).split("]")[-1].strip()), 500
    return jsonify(resultats=jeux[-1] if jeux else [])


@app.get("/api/graphe")
def graphe():
    noeuds = requete("""SELECT o.id_ouvrage, o.code, o.nom, o.type_ouvrage, r.code AS region, o.population_desservie
                        FROM distrib.Ouvrage o JOIN ref.Region r ON r.id_region = o.id_region ORDER BY r.code, o.type_ouvrage, o.code""")
    liens = requete("""SELECT a.code AS amont, b.code AS aval FROM distrib.Liaison_Hydraulique l
                       JOIN distrib.Ouvrage a ON a.id_ouvrage = l.id_amont JOIN distrib.Ouvrage b ON b.id_ouvrage = l.id_aval""")
    return jsonify(noeuds=noeuds, liens=liens)


@app.get("/api/notifications")
def notifications():
    return jsonify(requete("""SELECT TOP (25) n.statut, n.date_envoi, ab.canal, ab.destinataire, a.niveau, a.categorie, LEFT(a.message, 140) AS message
                              FROM pilotage.Notification n JOIN pilotage.Abonnement_Alerte ab ON ab.id_abonnement = n.id_abonnement
                              JOIN pilotage.Alerte a ON a.id_alerte = n.id_alerte ORDER BY n.id_notification DESC"""))


@app.get("/rapport")
def rapport():
    """Rapport mensuel imprimable (PDF via l'impression du navigateur)."""
    aujourd = dt.date.today()
    mois_prec = (aujourd.replace(day=1) - dt.timedelta(days=1))
    annee, mois = int(request.args.get("annee", mois_prec.year)), int(request.args.get("mois", mois_prec.month))
    if not (2020 <= annee <= 2100 and 1 <= mois <= 12):
        return "Paramètres invalides", 400
    jeux = requete("SET NOCOUNT ON; EXEC pilotage.sp_RapportMensuel @annee = ?, @mois = ?", annee, mois, ensembles=True)
    titres = ["Pluie du mois et normale", "Barrages", "Consommation par zone", "Eau de mer", "Rendement des secteurs",
              "Qualité de l'eau", "Facturation", "Alertes du mois"]
    national = requete("SELECT * FROM pilotage.vw_TableauBordNational")
    return render_template("rapport.html", annee=annee, mois=mois, sections=list(zip(titres, jeux)),
                           national=national[0] if national else {}, genere=dt.datetime.now())


@app.get("/api/admin")
def admin():
    jeux = requete("SET NOCOUNT ON; EXEC audit.sp_RapportPerformance", ensembles=True)
    sauvegardes = requete("""SELECT TOP (5) physical_device_name AS fichier, CAST(bs.backup_size / 1048576.0 AS DECIMAL(10,1)) AS taille_mo,
                                    bs.backup_finish_date AS terminee_le, bs.has_backup_checksums AS checksum
                             FROM msdb.dbo.backupset bs JOIN msdb.dbo.backupmediafamily mf ON mf.media_set_id = bs.media_set_id
                             WHERE bs.database_name = N'GestionEau' ORDER BY bs.backup_set_id DESC""")
    executions = requete("""SELECT TOP (14) etape, statut, duree_ms, debut FROM audit.Execution_Traitement ORDER BY id_execution DESC""")
    return jsonify(tables=jeux[0] if jeux else [], index_inutiles=jeux[1] if len(jeux) > 1 else [],
                   index_manquants=jeux[2] if len(jeux) > 2 else [], requetes=jeux[3] if len(jeux) > 3 else [],
                   sauvegardes=sauvegardes, executions=executions)


@app.get("/api/ouvrages")
def ouvrages():
    return jsonify(requete("""SELECT code, nom, type_ouvrage FROM distrib.Ouvrage
                              WHERE type_ouvrage IN ('BARRAGE','NAPPE','DESSALEMENT','STATION_TRAITEMENT','RESERVOIR') ORDER BY type_ouvrage, code"""))


@app.get("/api/impact/<code>")
def impact(code: str):
    jeux = requete("EXEC distrib.sp_AnalyseImpactPanne @code_ouvrage = ?", code, ensembles=True)
    return jsonify(detail=jeux[0] if jeux else [], synthese=(jeux[1][0] if len(jeux) > 1 and jeux[1] else {}))


@app.post("/api/scenario")
def scenario():
    p = request.get_json(force=True) or {}
    try:
        nom = str(p.get("nom") or "Scénario du tableau de bord")[:100]
        jours = int(p.get("nb_jours", 180))
        pluie = float(p.get("facteur_pluie", 1.0))
        temp = float(p.get("delta_temp", 0))
        reduc = float(p.get("reduction_conso_pct", 0))
    except (TypeError, ValueError):
        return jsonify(erreur="Paramètres invalides."), 400
    if not (7 <= jours <= 365 and 0 <= pluie <= 2 and -2 <= temp <= 5 and 0 <= reduc <= 60):
        return jsonify(erreur="Paramètres hors bornes (7-365 jours, pluie 0-2, température -2 à +5 °C, économies 0-60 %)."), 400
    try:
        jeux = requete("""SET NOCOUNT ON; EXEC pilotage.sp_SimulerScenario @nom = ?, @nb_jours = ?, @facteur_pluie = ?,
                          @delta_temp = ?, @reduction_conso_pct = ?""", nom, jours, pluie, temp, reduc,
                       ensembles=True, autocommit=True)       # le scénario gère (et annule) sa propre transaction
    except Exception as e:  # message lisible pour l'utilisateur
        return jsonify(erreur=str(e).split("]")[-1].strip()), 500
    return jsonify(resultats=jeux[0], trajectoire=jeux[1] if len(jeux) > 1 else [])


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--serveur", default=CONFIG["serveur"])
    ap.add_argument("--base", default=CONFIG["base"])
    ap.add_argument("--port", type=int, default=5000)
    a = ap.parse_args()
    CONFIG.update(serveur=a.serveur, base=a.base)
    app.run(host="127.0.0.1", port=a.port, debug=False)

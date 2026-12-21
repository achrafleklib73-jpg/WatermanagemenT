"""SIGIE-Q — plateforme web de surveillance de la qualité (5.1) et de supervision de la production d'eau potable (5.2).
Lit les vues et procédures de la base QualiteEau en direct.

    py -3.11 dashboard\\app.py [--serveur "localhost\\SQLEXPRESS"] [--port 5000]
    puis ouvrir http://127.0.0.1:5000

Sécurité : requêtes en lecture et procédures stockées, toujours PARAMÉTRÉES (aucune concaténation de saisie
dans le SQL). Les procédures de simulation sont exécutées dans une transaction ANNULÉE : consulter la
plateforme ne modifie jamais la base. Écoute en local uniquement.
"""
from __future__ import annotations

import argparse
import datetime as dt
import decimal
import json
import sys
from pathlib import Path

from flask import Flask, abort, jsonify, render_template, request, send_from_directory

RACINE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(RACINE))
from ia.donnees import connexion  # noqa: E402

RESULTATS = RACINE / "ia" / "resultats"
app = Flask(__name__)
CONFIG = {"serveur": r"localhost\SQLEXPRESS", "base": "QualiteEau"}


def _valeur(v):
    if isinstance(v, decimal.Decimal):
        return float(v)
    if isinstance(v, (dt.date, dt.datetime)):
        return v.isoformat()
    return v


def requete(sql: str, *params, ensembles: bool = False, annuler: bool = False):
    """Requête paramétrée -> liste de dicts (ou liste des jeux de résultats). annuler=True : tout est annulé à la fin."""
    conn = connexion(CONFIG["serveur"], CONFIG["base"])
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
        conn.rollback() if annuler else conn.commit()
        return jeux if ensembles else (jeux[0] if jeux else [])
    finally:
        conn.close()


def date_param(nom: str, defaut: str | None = None) -> str:
    v = request.args.get(nom, defaut)
    try:
        return dt.date.fromisoformat(v).isoformat()
    except (TypeError, ValueError):
        abort(400, f"Date invalide : {nom}")


def aujourd_hui() -> str:
    return requete("SELECT CONVERT(CHAR(10), MAX(date_mesure), 23) AS d FROM mesure.Mesure_Sonde")[0]["d"]


def debut_test() -> str:
    """Début de la période évaluée par l'IA (premières prévisions enregistrées)."""
    r = requete("SELECT CONVERT(CHAR(10), MIN(date_generation), 23) AS d FROM ia.Prevision")
    return r[0]["d"] if r and r[0]["d"] else aujourd_hui()


# ----------------------------------------------------------------------------- pages
@app.get("/")
def accueil():
    return render_template("index.html")


@app.get("/rapport")
def rapport():
    return render_template("rapport.html")


@app.get("/resultats/<path:fichier>")
def resultats(fichier: str):
    if not fichier.endswith(".png"):
        abort(404)
    return send_from_directory(RESULTATS, fichier)


# ----------------------------------------------------------------------------- vue d'ensemble
@app.get("/api/synthese")
def synthese():
    j = aujourd_hui()
    k = requete("""
        DECLARE @j DATE = ?;
        SELECT @j AS aujourd_hui,
          (SELECT COUNT(*) FROM terrain.Point_Surveillance WHERE actif = 1) AS points,
          (SELECT COUNT(*) FROM terrain.Point_Surveillance WHERE actif = 1 AND sonde_continue = 1) AS sondes,
          (SELECT COUNT(*) FROM pilotage.v_Alertes_Actives) AS alertes_actives,
          (SELECT COUNT(*) FROM pilotage.v_Alertes_Actives WHERE niveau = 'Critique') AS alertes_critiques,
          (SELECT COUNT(*) FROM pilotage.Incident WHERE date_detection > DATEADD(DAY, -30, @j)) AS incidents_30j,
          (SELECT COUNT(*) FROM pilotage.Intervention WHERE statut <> 'CLOTUREE') AS interventions_ouvertes,
          (SELECT CAST(100.0 * SUM(CAST(conforme AS INT)) / NULLIF(COUNT(*), 0) AS DECIMAL(5,1)) FROM traitement.Lot_Production
             WHERE date_production > DATEADD(DAY, -30, @j)) AS lots_conformes_30j_pct,
          (SELECT CAST(AVG(cout_dh_m3) AS DECIMAL(6,3)) FROM traitement.v_Bilan_Production WHERE date_exploitation > DATEADD(DAY, -30, @j)) AS cout_dh_m3_30j,
          (SELECT COUNT(*) FROM traitement.v_Etat_Equipements WHERE etat <> 'NORMAL') AS equipements_a_surveiller,
          (SELECT COUNT(*) FROM ia.Entrainement WHERE en_production = 1) AS modeles_en_production;
    """, j)[0]
    perf = requete("SELECT * FROM pilotage.v_Performance_Detection")
    cat = requete("""SELECT categorie, niveau, COUNT(*) AS n FROM pilotage.Alerte WHERE date_alerte > DATEADD(DAY, -90, CAST(? AS DATE))
                     GROUP BY categorie, niveau ORDER BY categorie""", j)
    return jsonify(kpi=k, detection=perf[0] if perf else {}, alertes_90j=cat)


@app.get("/api/carte")
def carte():
    points = requete("SELECT * FROM terrain.v_Etat_Points ORDER BY pk_km")
    sources = requete("""SELECT s.code, s.nom, s.type_source, s.pk_km,
                         (SELECT COUNT(*) FROM pilotage.Incident i WHERE i.id_source_presumee = s.id_source) AS incidents
                         FROM terrain.Source_Pollution s ORDER BY s.pk_km""")
    return jsonify(points=points, sources=sources)


# ----------------------------------------------------------------------------- 5.1 surveillance
GRANDEURS = {"turbidite_ntu", "conductivite_us", "oxygene_mg_l", "ammonium_mg_l", "nitrates_mg_l", "cot_mg_l", "ph",
             "temperature_c", "chlorophylle_ug_l", "phycocyanine_ug_l"}


@app.get("/api/sondes")
def sondes():
    point = request.args.get("point", "OER-AVAL-INDUS")
    jours = min(int(request.args.get("jours", 180)), 730)
    serie = requete("""SELECT date_mesure, statut_donnee, impute, temperature_c, ph, conductivite_us, turbidite_ntu, oxygene_mg_l,
                              nitrates_mg_l, ammonium_mg_l, cot_mg_l, chlorophylle_ug_l, phycocyanine_ug_l
                       FROM mesure.v_Sonde_Nettoyee WHERE point = ? AND date_mesure > DATEADD(DAY, -?, (SELECT MAX(date_mesure) FROM mesure.Mesure_Sonde))
                       ORDER BY date_mesure""", point, jours)
    scores = requete("""SELECT s.date_score, s.score / NULLIF(s.seuil, 0) AS score_relatif, s.est_anomalie
                        FROM ia.Score_Anomalie s JOIN ia.Entrainement e ON e.id_entrainement = s.id_entrainement AND e.en_production = 1
                        JOIN terrain.Point_Surveillance p ON p.id_point = s.id_objet AND p.code = ?
                        WHERE s.type_objet = 'POINT' ORDER BY s.date_score""", point)
    labo = requete("""SELECT date_prelevement, parametre, valeur, unite, est_conforme, classe_qualite FROM mesure.v_Resultats
                      WHERE point = ? AND date_prelevement > DATEADD(DAY, -?, (SELECT MAX(date_mesure) FROM mesure.Mesure_Sonde))
                        AND parametre IN ('TURB','NH4','NO3','COT','ECOLI','PB','CR','PEST','CHLA','O2','COND')
                      ORDER BY date_prelevement""", point, jours)
    return jsonify(serie=serie, scores=scores, labo=labo)


@app.get("/api/validation_sondes")
def validation_sondes():
    j = aujourd_hui()
    return jsonify(requete("EXEC mesure.sp_ValiderSondesParLabo @debut = ?, @fin = ?", (dt.date.fromisoformat(j) - dt.timedelta(days=365)).isoformat(), j))


@app.get("/api/rapport_point")
def rapport_point():
    j = aujourd_hui()
    d = (dt.date.fromisoformat(j) - dt.timedelta(days=365)).isoformat()
    ccme, params = requete("EXEC mesure.sp_RapportQualitePoint @code_point = ?, @debut = ?, @fin = ?",
                           request.args.get("point", "CAPTAGE-OER"), d, j, ensembles=True)
    return jsonify(ccme=ccme[0] if ccme else {}, parametres=params)


@app.get("/api/carte_contamination")
def carte_contamination():
    j = aujourd_hui()
    d = (dt.date.fromisoformat(j) - dt.timedelta(days=365)).isoformat()
    return jsonify(requete("EXEC terrain.sp_CarteContamination @code_parametre = ?, @debut = ?, @fin = ?", request.args.get("parametre", "NH4"), d, j))


@app.get("/api/incidents")
def incidents():
    inc = requete("""SELECT TOP (200) id_incident, date_detection, point, pk_km, origine_detection, score, statut, source_presumee,
                            methode_tracage, confiance, source_reelle, type_evenement, delai_detection_j, tracage_correct, signature_observee
                     FROM pilotage.v_Incidents ORDER BY date_detection DESC, id_incident DESC""")
    return jsonify(incidents=inc, performance=(requete("SELECT * FROM pilotage.v_Performance_Detection") or [{}])[0])


@app.get("/api/incident/<int:id_incident>")
def incident(id_incident: int):
    det = requete("SELECT * FROM pilotage.v_Incidents WHERE id_incident = ?", id_incident)
    if not det:
        abort(404)
    prop = requete("""SELECT p.code AS point, p.type_point, pp.date_arrivee_prevue, pp.attenuation FROM pilotage.Prevision_Propagation pp
                      JOIN terrain.Point_Surveillance p ON p.id_point = pp.id_point WHERE pp.id_incident = ? ORDER BY p.pk_km""", id_incident)
    trac = requete("""SELECT s.code AS source, s.nom, t.probabilite, t.rang FROM ia.Tracage t
                      JOIN ia.Entrainement e ON e.id_entrainement = t.id_entrainement AND e.en_production = 1
                      JOIN pilotage.Incident i ON i.id_point_detection = t.id_point AND i.date_detection = t.date_detection
                      JOIN terrain.Source_Pollution s ON s.id_source = t.id_source
                      WHERE i.id_incident = ? ORDER BY t.rang""", id_incident)
    sig = requete("""SELECT TOP (5) code AS source, nom, similarite, rang FROM pilotage.Incident i
                     CROSS APPLY terrain.fn_TracerParEmpreinte(i.id_point_detection, i.signature_observee) f
                     WHERE i.id_incident = ? AND i.signature_observee IS NOT NULL ORDER BY rang""", id_incident)
    interv = requete("SELECT type_intervention, objet, priorite, statut, date_ouverture FROM pilotage.Intervention WHERE id_incident = ?", id_incident)
    return jsonify(incident=det[0], propagation=prop, tracage_ia=trac, tracage_signature=sig, interventions=interv)


@app.get("/api/sources_amont")
def sources_amont():
    return jsonify(requete("EXEC terrain.sp_SourcesAmont @code_point = ?", request.args.get("point", "CAPTAGE-OER")))


@app.post("/api/simuler_deversement")
def simuler_deversement():
    p = request.get_json(force=True)
    impact, synthese_ = requete("""SET NOCOUNT ON; DECLARE @d NVARCHAR(100);
        EXEC pilotage.sp_SimulerDeversement @code_source = ?, @date = ?, @intensite = ?, @duree_j = ?, @afficher = 1, @decision = @d OUTPUT;""",
                                str(p.get("source", "TANNERIE")), aujourd_hui(), float(p.get("intensite", 1.5)), int(p.get("duree", 2)),
                                ensembles=True, annuler=True)
    return jsonify(impact=impact, synthese=synthese_[0] if synthese_ else {})


@app.get("/api/eutrophisation")
def eutrophisation():
    j = aujourd_hui()
    etat = requete("EXEC terrain.sp_EtatTrophique @debut = ?, @fin = ?", (dt.date.fromisoformat(j) - dt.timedelta(days=729)).isoformat(), j)
    serie = requete("""SELECT date_mesure, chlorophylle_ug_l, phycocyanine_ug_l, temperature_c FROM mesure.v_Sonde_Nettoyee
                       WHERE point = 'RET-SURFACE' ORDER BY date_mesure""")
    prev = requete("""SELECT pv.date_cible, pv.valeur, pv.borne_basse, pv.borne_haute FROM ia.Prevision pv
                      JOIN ia.Entrainement e ON e.id_entrainement = pv.id_entrainement AND e.en_production = 1
                      WHERE pv.type_prevision = 'CHLOROPHYLLE_RETENUE' AND pv.horizon_j = 7 ORDER BY pv.date_cible""")
    seuil = requete("SELECT ref.fn_Parametre('SEUIL_CHLOROPHYLLE_BLOOM') AS s")[0]["s"]
    return jsonify(etat=etat, serie=serie, prevision_j7=prev, seuil=seuil)


@app.get("/api/microbiologie")
def microbiologie():
    point = request.args.get("point", "OER-AVAL-VILLE")
    risque = requete("""SELECT pv.date_cible, pv.valeur FROM ia.Prevision pv
                        JOIN ia.Entrainement e ON e.id_entrainement = pv.id_entrainement AND e.en_production = 1
                        JOIN terrain.Point_Surveillance p ON p.id_point = pv.id_point AND p.code = ?
                        WHERE pv.type_prevision = 'RISQUE_ECOLI' ORDER BY pv.date_cible""", point)
    labo = requete("""SELECT date_prelevement, valeur FROM mesure.v_Resultats WHERE point = ? AND parametre = 'ECOLI'
                      AND date_prelevement >= (SELECT DATEADD(DAY, -30, MIN(date_generation)) FROM ia.Prevision) ORDER BY date_prelevement""", point)
    return jsonify(risque=risque, labo=labo)


# ----------------------------------------------------------------------------- 5.2 station
@app.get("/api/station")
def station():
    st = request.args.get("station", "ST-OER")
    jours = min(int(request.args.get("jours", 180)), 730)
    serie = requete("""SELECT date_exploitation, volume_produit_m3, turbidite_brute, cot_brut, ammonium_brut, nitrates_brut,
                              dose_coagulant_mg_l, dose_cap_mg_l, dose_chlore_mg_l, taux_denitratation_pct, turbidite_traitee,
                              chlore_residuel_mg_l, thm_ug_l, aluminium_ug_l, nitrates_traite, cout_dh_m3, kwh_par_m3, nb_violations,
                              violations, lot_conforme, mode_pilotage
                       FROM traitement.v_Bilan_Production WHERE station = ?
                         AND date_exploitation > DATEADD(DAY, -?, (SELECT MAX(date_exploitation) FROM traitement.Exploitation))
                       ORDER BY date_exploitation""", st, jours)
    reco = requete("""SELECT date_cible, origine, statut, coag_operateur, coag_reco, cap_operateur, cap_reco, chlore_operateur, chlore_reco,
                             cout_operateur_dh_m3, cout_reco_dh_m3, gain_pct, violations_operateur, violations_reco, thm_reco, chlore_res_reco
                      FROM traitement.v_Comparaison_Dosage WHERE station = ? AND date_cible >= ? ORDER BY date_cible, origine""", st, debut_test())
    return jsonify(serie=serie, recommandations=reco)


@app.get("/api/optimisation")
def optimisation():
    j = aujourd_hui()
    bilan = requete("EXEC traitement.sp_BilanOptimisation @debut = ?, @fin = ?", debut_test(), j)
    kpi = requete("EXEC traitement.sp_IndicateursPerformance @debut = ?, @fin = ?", (dt.date.fromisoformat(j) - dt.timedelta(days=364)).isoformat(), j)
    return jsonify(bilan=bilan, indicateurs=kpi)


@app.get("/api/anticipation")
def anticipation():
    d = date_param("date", aujourd_hui())
    plan = requete("SET NOCOUNT ON; EXEC traitement.sp_AnticiperEauBrute @date = ?, @afficher = 1;", d, annuler=True)
    return jsonify(date=d, plan=plan)


@app.post("/api/simuler_traitement")
def simuler_traitement():
    p = {k: float(v) for k, v in request.get_json(force=True).items()}
    r = requete("""EXEC traitement.sp_SimulerTraitement @turbidite = ?, @cot = ?, @ammonium = ?, @temperature = ?, @pesticides = ?, @nitrates = ?,
                   @dose_coagulant = ?, @dose_cap = ?, @dose_chlore = ?, @taux_denitratation = ?""",
                p["turbidite"], p["cot"], p["ammonium"], p["temperature"], p["pesticides"], p["nitrates"],
                p["coagulant"], p["cap"], p["chlore"], p.get("denitratation", 0.0))
    return jsonify(r[0] if r else {})


@app.get("/api/conformite")
def conformite():
    j = aujourd_hui()
    lots, analyses, reseau, detail = requete("EXEC traitement.sp_ControleConformite @debut = ?, @fin = ?",
                                             (dt.date.fromisoformat(j) - dt.timedelta(days=364)).isoformat(), j, ensembles=True)
    return jsonify(lots=lots, analyses=analyses[:20], reseau=reseau, lots_non_conformes=detail[:30])


@app.get("/api/equipements")
def equipements():
    return jsonify(requete("SELECT * FROM traitement.v_Etat_Equipements ORDER BY station, code"))


@app.get("/api/equipement/<code>")
def equipement(code: str):
    mesures = requete("""SELECT m.date_mesure, m.vibration_mm_s, m.temperature_palier_c, m.courant_a, m.debit_m3h, m.perte_charge_m
                         FROM traitement.Mesure_Equipement m JOIN traitement.Equipement eq ON eq.id_equipement = m.id_equipement
                         WHERE eq.code = ? ORDER BY m.date_mesure""", code)
    scores = requete("""SELECT s.date_score, s.score / NULLIF(s.seuil, 0) AS score_relatif, s.est_anomalie, s.detail FROM ia.Score_Anomalie s
                        JOIN ia.Entrainement e ON e.id_entrainement = s.id_entrainement AND e.en_production = 1
                        JOIN traitement.Equipement eq ON eq.id_equipement = s.id_objet AND eq.code = ?
                        WHERE s.type_objet = 'EQUIPEMENT' ORDER BY s.date_score""", code)
    pannes = requete("""SELECT p.date_panne, p.type_panne, p.duree_arret_h FROM traitement.Panne p
                        JOIN traitement.Equipement eq ON eq.id_equipement = p.id_equipement WHERE eq.code = ? ORDER BY p.date_panne""", code)
    return jsonify(mesures=mesures, scores=scores, pannes=pannes)


@app.get("/api/tracabilite")
def tracabilite():
    secteur = request.args.get("secteur", "SECT-C")
    d = date_param("date", aujourd_hui())
    jeux = requete("EXEC reseau.sp_TracerEau @code_secteur = ?, @date = ?", secteur, d, ensembles=True)
    noms = ["chemins", "lots", "pollutions_amont", "qualite_secteur", "analyses_robinet"]
    return jsonify({n: (jeux[i] if i < len(jeux) else []) for i, n in enumerate(noms)})


# ----------------------------------------------------------------------------- IA et pilotage
@app.get("/api/ia")
def ia():
    modeles = requete("""SELECT code, nom, sous_partie, type_probleme, architecture, id_entrainement, date_entrainement, duree_s, nb_epoques,
                                nb_app, nb_test, en_production, metrique, valeur_modele, reference, valeur_reference, verdict
                         FROM ia.v_Performance_Modeles ORDER BY sous_partie, code""")
    derive = requete("""SELECT modele, type_prevision, horizon_j, COUNT(*) AS n, CAST(AVG(ABS(prevu - observe)) AS DECIMAL(10,4)) AS mae
                        FROM ia.v_Erreur_Previsions WHERE observe IS NOT NULL GROUP BY modele, type_prevision, horizon_j ORDER BY modele, type_prevision, horizon_j""")
    fichier = RESULTATS / "metriques.json"
    graphiques = {}
    if fichier.exists():
        graphiques = {k: v.get("graphiques", []) for k, v in json.loads(fichier.read_text(encoding="utf-8")).items()}
    return jsonify(modeles=modeles, erreurs=derive, graphiques=graphiques)


@app.get("/api/alertes")
def alertes():
    return jsonify(requete("""SELECT TOP (300) id_alerte, date_alerte, categorie, niveau, origine, message, point, station, equipement
                              FROM pilotage.v_Alertes_Actives ORDER BY gravite DESC, date_alerte DESC"""))


@app.get("/api/interventions")
def interventions():
    return jsonify(requete("""SELECT TOP (200) id_intervention, type_intervention, objet, priorite, statut, date_ouverture
                              FROM pilotage.Intervention WHERE statut <> 'CLOTUREE' ORDER BY priorite, date_ouverture DESC"""))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--serveur", default=CONFIG["serveur"])
    p.add_argument("--base", default=CONFIG["base"])
    p.add_argument("--port", type=int, default=5000)
    a = p.parse_args()
    CONFIG.update(serveur=a.serveur, base=a.base)
    app.run(host="127.0.0.1", port=a.port, debug=False)


if __name__ == "__main__":
    main()

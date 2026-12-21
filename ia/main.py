"""SIGIE — point d'entrée de l'intelligence artificielle.

Exemples :
    py -3.11 -m ia.main --source sql --serveur "localhost\\SQLEXPRESS"      # entraîne, écrit dans la base, ferme la boucle
    py -3.11 -m ia.main --source sql --exporter-csv                          # fige un instantané pour le mode hors ligne
    py -3.11 -m ia.main --source csv                                         # sans SQL Server (démonstration)
    py -3.11 -m ia.main --source sql --taches consommation fuites
"""
from __future__ import annotations

import argparse
import json
import sys
import time
from datetime import datetime

from . import config  # noqa: F401  (doit précéder TensorFlow)
import keras

from . import donnees, graphiques, registre
from .config import DOSSIER_DEMO, DOSSIER_RESULTATS, GRAINE
from .taches import apports, compteurs, consommation, fuites, horizon, qualite

TACHES = ["consommation", "horizon", "apports", "fuites", "qualite", "compteurs"]


def arguments():
    p = argparse.ArgumentParser(description="SIGIE — entraînement des réseaux de neurones")
    p.add_argument("--source", choices=["sql", "csv"], default="sql")
    p.add_argument("--serveur", default=r"localhost\SQLEXPRESS")
    p.add_argument("--base", default="GestionEau")
    p.add_argument("--utilisateur", default=None, help="authentification SQL (mot de passe : variable SQL_PASSWORD)")
    p.add_argument("--taches", nargs="+", choices=TACHES, default=TACHES)
    p.add_argument("--exporter-csv", action="store_true", help="enregistre un instantané CSV des données")
    p.add_argument("--sans-ecriture", action="store_true", help="n'écrit rien dans la base")
    p.add_argument("--sans-traitement", action="store_true", help="ne lance pas le traitement quotidien à la fin")
    return p.parse_args()


def rapport_markdown(registre: dict) -> str:
    """Rapport lisible de TOUS les modèles connus (les exécutions partielles complètent le registre local)."""
    ordre = ["MLP_CONSO", "TRANSFO_CONSO_7J", "GRU_APPORT", "LSTM_APPORT", "CNN_APPORT", "NBM_FUITES", "AE_COMPTEURS", "MLP_QUALITE"]
    codes = sorted(registre, key=lambda c: ordre.index(c) if c in ordre else 99)
    l = [f"# Résultats de l'IA — mis à jour le {datetime.now():%d/%m/%Y %H:%M}", "",
         "Données **synthétiques** : avec des mesures réelles, les erreurs seront plus grandes. "
         "Chaque déploiement régénère des données aléatoires : les valeurs varient légèrement d'une exécution à l'autre.", "",
         "| Modèle | Métrique | Réseau | Référence | Valeur réf. | Verdict | Entraîné le |", "|---|---|---|---|---|---|---|"]
    for c in codes:
        e, m = registre[c], registre[c]["metriques"]
        l.append(f"| {c} | {m['metrique_principale']} | **{m['valeur_modele']}** | {m['reference']} | "
                 f"{m['valeur_reference']} | {m['verdict']} | {e.get('date', '—')} |")
    l += ["", "## Détail des métriques", ""]
    for c in codes:
        e = registre[c]
        ecr = e.get("ecriture") or {}
        l += [f"### {c}", "",
              f"- Apprentissage : {e['nb_app']} exemples, test : {e['nb_test']}, époques : {e['nb_epoques']}, durée : {e['duree_s']} s",
              f"- Écrit dans la base : entraînement n° {ecr.get('id_entrainement', '—')}, "
              f"{ecr.get('previsions', 0)} prévisions, {ecr.get('scores', 0)} scores",
              "", "```json", json.dumps(e["metriques"], ensure_ascii=False, indent=2, default=str), "```", ""]
        l += [f"![{g}]({g})" for g in e.get("graphiques", [])] + [""]
    return "\n".join(l)


def main() -> int:
    a = arguments()
    keras.utils.set_random_seed(GRAINE)
    (DOSSIER_RESULTATS / "modeles").mkdir(parents=True, exist_ok=True)
    t0 = time.time()

    conn = None
    if a.source == "sql":
        conn = donnees.connexion(a.serveur, a.base, a.utilisateur)
        d = donnees.charger_sql(conn)
        print(f"Données lues depuis SQL Server ({a.serveur}/{a.base}).")
        if a.exporter_csv:
            donnees.sauvegarder_csv(d, DOSSIER_DEMO)
            print(f"Instantané CSV enregistré dans {DOSSIER_DEMO}")
    else:
        d = donnees.charger_csv(DOSSIER_DEMO)
        print(f"Données lues depuis l'instantané CSV ({DOSSIER_DEMO}).")
    for nom, df in d.items():
        print(f"  {nom:<13} {len(df):>7} lignes")

    resultats = []
    etapes = {"consommation": lambda: [consommation.entrainer(d["consommation"], d["calendrier"], DOSSIER_RESULTATS)],
              "apports": lambda: apports.entrainer(d["barrages"], DOSSIER_RESULTATS),
              "fuites": lambda: [fuites.entrainer(d["secteurs"], DOSSIER_RESULTATS)],
              "qualite": lambda: [qualite.entrainer(d["qualite"], DOSSIER_RESULTATS)],
              "horizon": lambda: [horizon.entrainer(d["consommation"], d["calendrier"], DOSSIER_RESULTATS)],
              "compteurs": lambda: [compteurs.entrainer(d["abonnes"], DOSSIER_RESULTATS)]}
    for t in a.taches:
        print(f"\n>>> Tâche : {t}")
        for r in etapes[t]():
            resultats.append(r)
            m = r.metriques
            print(f"  {r.code_modele:<12} {m['metrique_principale']:<22} modèle = {m['valeur_modele']:<10} "
                  f"{m['reference']} = {m['valeur_reference']}  -> {m['verdict']}")

    hist = {r.code_modele: r.historique for r in resultats if r.historique}
    if hist:
        graphiques.courbes_apprentissage(hist, DOSSIER_RESULTATS, "courbes_apprentissage.png")

    ecritures = {}
    if conn is not None and not a.sans_ecriture:
        print("\n>>> Écriture dans SQL Server (registre des modèles, prévisions, scores)")
        for r in resultats:
            ecritures[r.code_modele] = registre.enregistrer(conn, r)
            print(f"  {r.code_modele:<12} {ecritures[r.code_modele]}")
        if not a.sans_traitement:
            print("\n>>> Traitement quotidien (les sorties de l'IA deviennent des décisions)")
            for etape, statut, duree_ms, message in registre.traitement_quotidien(conn):
                print(f"  {statut:<7} {etape:<40} {duree_ms or 0:>6} ms {message or ''}")
        conn.close()

    duree = time.time() - t0
    fichier = DOSSIER_RESULTATS / "metriques.json"
    registre_local = json.loads(fichier.read_text(encoding="utf-8")) if fichier.exists() else {}
    for r in resultats:                      # fusion : une exécution partielle ne fait pas disparaître les autres modèles
        registre_local[r.code_modele] = {
            "date": f"{datetime.now():%d/%m/%Y %H:%M}", "metriques": r.metriques, "hyperparametres": r.hyperparametres,
            "duree_s": r.duree_s, "nb_app": r.nb_app, "nb_test": r.nb_test, "nb_epoques": r.nb_epoques,
            "graphiques": [g.replace("\\", "/").split("/")[-1] for g in r.graphiques], "ecriture": ecritures.get(r.code_modele)}
    fichier.write_text(json.dumps(registre_local, ensure_ascii=False, indent=2, default=str), encoding="utf-8")
    (DOSSIER_RESULTATS / "RESULTATS_IA.md").write_text(rapport_markdown(registre_local), encoding="utf-8")
    print(f"\nTerminé en {duree:.0f} s. Résultats : {DOSSIER_RESULTATS}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

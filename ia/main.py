"""SIGIE-Q — intelligence artificielle de la partie 5 (qualité de l'eau et production d'eau potable).

Exemples :
    py -3.11 -m ia.main --source sql --serveur "localhost\\SQLEXPRESS"      # entraîne, écrit dans la base, rejoue la chaîne T-SQL
    py -3.11 -m ia.main --source sql --exporter-csv                          # fige aussi un instantané pour le mode hors ligne
    py -3.11 -m ia.main --source csv                                         # sans SQL Server (démonstration)
    py -3.11 -m ia.main --source sql --taches qualite bloom
"""
from __future__ import annotations

import argparse
import json
import sys
import time
from datetime import datetime

from . import config  # noqa: F401  (doit précéder TensorFlow)

from . import donnees, graphiques, registre  # noqa: E402
from .config import BASE_PAR_DEFAUT, DOSSIER_DEMO, DOSSIER_RESULTATS  # noqa: E402
from .modeles import fixer_graines  # noqa: E402
from .taches import bloom, bornes_temporelles, ecoli, maintenance, pollution, procede, qualite, tracage  # noqa: E402

# l'ordre compte : le traçage utilise les anomalies détectées par le modèle de pollution
TACHES = ["qualite", "pollution", "tracage", "bloom", "ecoli", "procede", "maintenance"]
ORDRE_MODELES = ["GRU_QUALITE", "LSTM_QUALITE", "NBM_POLLUTION", "MLP_TRACAGE", "GRU_BLOOM", "MLP_ECOLI", "MLP_PROCEDE", "AE_MAINTENANCE"]
SOUS_PARTIE = {"GRU_QUALITE": "5.1", "LSTM_QUALITE": "5.1", "NBM_POLLUTION": "5.1", "MLP_TRACAGE": "5.1", "GRU_BLOOM": "5.1",
               "MLP_ECOLI": "5.1", "MLP_PROCEDE": "5.2", "AE_MAINTENANCE": "5.2"}


def arguments():
    p = argparse.ArgumentParser(description="SIGIE-Q — entraînement des réseaux de neurones (partie 5)")
    p.add_argument("--source", choices=["sql", "csv"], default="sql")
    p.add_argument("--serveur", default=r"localhost\SQLEXPRESS")
    p.add_argument("--base", default=BASE_PAR_DEFAUT)
    p.add_argument("--utilisateur", default=None, help="authentification SQL (mot de passe : variable SQL_PASSWORD)")
    p.add_argument("--taches", nargs="+", choices=TACHES, default=TACHES)
    p.add_argument("--exporter-csv", action="store_true", help="enregistre un instantané CSV des données")
    p.add_argument("--sans-ecriture", action="store_true", help="n'écrit rien dans la base")
    p.add_argument("--sans-rejeu", action="store_true", help="ne rejoue pas la chaîne de décision T-SQL")
    return p.parse_args()


def rapport_markdown(reg: dict) -> str:
    codes = sorted(reg, key=lambda c: ORDRE_MODELES.index(c) if c in ORDRE_MODELES else 99)
    lignes = [f"# Résultats de l'IA — partie 5 — mis à jour le {datetime.now():%d/%m/%Y %H:%M}", "",
              "Données **synthétiques** générées par `database/10_generation_donnees.sql` (vérité terrain connue). "
              "Chaque modèle est comparé à une référence simple sur une période de test **postérieure** à l'apprentissage. "
              "Quand l'IA ne bat pas la référence, le verdict le dit.", "",
              "| Sous-partie | Modèle | Métrique | IA | Référence | Valeur réf. | Verdict |", "|---|---|---|---|---|---|---|"]
    for c in codes:
        m = reg[c]["metriques"]
        lignes.append(f"| {SOUS_PARTIE.get(c, '')} | {c}{' (production)' if reg[c].get('en_production') else ''} | {m['metrique_principale']} | "
                      f"**{m['valeur_modele']}** | {m['reference']} | {m['valeur_reference']} | {m['verdict']} |")
    lignes += ["", "## Détail des métriques", ""]
    for c in codes:
        e = reg[c]
        ecr = e.get("ecriture") or {}
        lignes += [f"### {c}", "",
                   f"- Apprentissage : {e['nb_app']} exemples, test : {e['nb_test']}, époques : {e['nb_epoques']}, durée : {e['duree_s']} s",
                   f"- Écrit dans la base : {json.dumps(ecr, ensure_ascii=False) if ecr else '—'}",
                   "", "```json", json.dumps(e["metriques"], ensure_ascii=False, indent=2, default=str), "```", ""]
        lignes += [f"![{g}]({g})" for g in e.get("graphiques", [])] + [""]
    return "\n".join(lignes)


def main() -> int:
    a = arguments()
    fixer_graines()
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

    taches = list(a.taches)
    if "tracage" in taches and "pollution" not in taches:
        taches.insert(taches.index("tracage"), "pollution")      # dépendance
    taches.sort(key=TACHES.index)

    contexte, resultats = {"debut_test": bornes_temporelles(d["sondes"]["date_mesure"])[1]}, []
    etapes = {"qualite": lambda: qualite.executer(d, DOSSIER_RESULTATS),
              "pollution": lambda: [pollution.executer(d, DOSSIER_RESULTATS, contexte)],
              "tracage": lambda: [tracage.executer(d, DOSSIER_RESULTATS, contexte)],
              "bloom": lambda: [bloom.executer(d, DOSSIER_RESULTATS, contexte)],
              "ecoli": lambda: [ecoli.executer(d, DOSSIER_RESULTATS, contexte)],
              "procede": lambda: [procede.executer(d, DOSSIER_RESULTATS, contexte)],
              "maintenance": lambda: [maintenance.executer(d, DOSSIER_RESULTATS, contexte)]}
    for t in taches:
        print(f"\n>>> Tâche : {t}")
        for r in etapes[t]():
            resultats.append(r)
            m = r.metriques
            print(f"  {r.code_modele:<15} {m['metrique_principale']}\n"
                  f"  {'':<15} IA = {m['valeur_modele']} | {m['reference']} = {m['valeur_reference']} -> {m['verdict']}")

    hist = {r.code_modele: r.historique for r in resultats if r.historique and "val_loss" in r.historique}
    if hist:
        graphiques.courbes_apprentissage(hist, DOSSIER_RESULTATS, "courbes_apprentissage.png")

    ecritures = {}
    if conn is not None and not a.sans_ecriture:
        print("\n>>> Écriture dans SQL Server (registre, prévisions, scores, traçages, recommandations)")
        for r in resultats:
            ecritures[r.code_modele] = registre.enregistrer(conn, r)
            print(f"  {r.code_modele:<15} {ecritures[r.code_modele]}")
        if not a.sans_rejeu and "debut_test" in contexte:
            fin = d["sondes"]["date_mesure"].max().date()
            debut = contexte["debut_test"].date()
            print(f"\n>>> Rejeu de la chaîne de décision T-SQL du {debut} au {fin}")
            incidents, alertes, interventions = registre.rejouer(conn, debut, fin)
            print(f"  {incidents} incidents, {alertes} alertes, {interventions} interventions")
        conn.close()

    fichier = DOSSIER_RESULTATS / "metriques.json"
    reg = json.loads(fichier.read_text(encoding="utf-8")) if fichier.exists() else {}
    reg = {k: v for k, v in reg.items() if k in ORDRE_MODELES}
    for r in resultats:                      # fusion : une exécution partielle ne fait pas disparaître les autres modèles
        reg[r.code_modele] = {
            "date": f"{datetime.now():%d/%m/%Y %H:%M}", "sous_partie": SOUS_PARTIE.get(r.code_modele), "en_production": r.en_production,
            "metriques": registre._propre(r.metriques), "hyperparametres": r.hyperparametres, "duree_s": r.duree_s,
            "nb_app": r.nb_app, "nb_test": r.nb_test, "nb_epoques": r.nb_epoques,
            "graphiques": [g_.replace("\\", "/").split("/")[-1] for g_ in r.graphiques], "ecriture": ecritures.get(r.code_modele)}
    fichier.write_text(json.dumps(reg, ensure_ascii=False, indent=2, default=str), encoding="utf-8")
    (DOSSIER_RESULTATS / "RESULTATS_IA.md").write_text(rapport_markdown(reg), encoding="utf-8")
    print(f"\nTerminé en {time.time() - t0:.0f} s. Résultats : {DOSSIER_RESULTATS}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

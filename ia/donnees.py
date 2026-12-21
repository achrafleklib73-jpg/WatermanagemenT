"""Accès aux données : procédures d'export SQL Server, instantané CSV pour le mode hors ligne."""
from __future__ import annotations

import os
from pathlib import Path

import pandas as pd

# jeu de données -> (procédure d'export, colonne date)
EXPORTS = {
    "consommation": ("EXEC ia.sp_Export_Consommation", "date_conso"),
    "barrages":     ("EXEC ia.sp_Export_Barrage", "date_mesure"),
    "secteurs":     ("EXEC ia.sp_Export_Secteurs", "date_mesure"),
    "qualite":      ("EXEC ia.sp_Export_Qualite", "date_prelevement"),
    "calendrier":   ("SELECT date_jour, jour_semaine, CAST(est_ferie AS INT) AS est_ferie, "
                     "CAST(est_ramadan AS INT) AS est_ramadan FROM ref.Calendrier", "date_jour"),
    "abonnes":      ("EXEC ia.sp_Export_Abonnes", "periode"),
}
TEXTE = {"nom_zone", "type_zone", "nom_barrage", "code", "type_point", "type_abonne", "anomalie_reelle", "anomalie_debut"}


def pilote_odbc() -> str:
    """Choisit le pilote ODBC SQL Server le plus récent installé."""
    import pyodbc
    disponibles = pyodbc.drivers()
    for nom in ("ODBC Driver 18 for SQL Server", "ODBC Driver 17 for SQL Server", "SQL Server"):
        if nom in disponibles:
            return nom
    raise RuntimeError("Aucun pilote ODBC SQL Server trouvé. Installer 'ODBC Driver 18 for SQL Server'.")


def connexion(serveur: str, base: str = "GestionEau", utilisateur: str | None = None, pilote: str | None = None,
              autocommit: bool = False):
    import pyodbc
    chaine = (f"DRIVER={{{pilote or pilote_odbc()}}};SERVER={serveur};DATABASE={base};"
              "TrustServerCertificate=yes;Encrypt=no;")
    if utilisateur:  # authentification SQL : mot de passe lu dans l'environnement, jamais en clair dans le code
        chaine += f"UID={utilisateur};PWD={os.environ.get('SQL_PASSWORD', '')};"
    else:
        chaine += "Trusted_Connection=yes;"
    return pyodbc.connect(chaine, autocommit=autocommit)


def typer(df: pd.DataFrame, colonne_date: str) -> pd.DataFrame:
    """Decimal (pyodbc) -> float, dates -> datetime64."""
    for c in df.columns:
        if c == colonne_date or c in TEXTE:
            continue
        df[c] = pd.to_numeric(df[c], errors="coerce")
    df[colonne_date] = pd.to_datetime(df[colonne_date])
    return df.reset_index(drop=True)


def lire_requete(conn, requete: str) -> pd.DataFrame:
    cur = conn.cursor()
    cur.execute(requete)
    colonnes = [c[0] for c in cur.description]
    return pd.DataFrame.from_records([tuple(r) for r in cur.fetchall()], columns=colonnes)


def charger_sql(conn) -> dict[str, pd.DataFrame]:
    return {nom: typer(lire_requete(conn, req), col) for nom, (req, col) in EXPORTS.items()}


def sauvegarder_csv(donnees: dict[str, pd.DataFrame], dossier: Path) -> None:
    dossier.mkdir(parents=True, exist_ok=True)
    for nom, df in donnees.items():
        df.to_csv(dossier / f"{nom}.csv", index=False, encoding="utf-8")


def charger_csv(dossier: Path) -> dict[str, pd.DataFrame]:
    manquants = [n for n in EXPORTS if not (dossier / f"{n}.csv").exists()]
    if manquants:
        raise FileNotFoundError(f"Instantané incomplet dans {dossier} : {', '.join(manquants)}. "
                                "Lancer d'abord : py -3.11 -m ia.main --source sql --exporter-csv")
    return {nom: typer(pd.read_csv(dossier / f"{nom}.csv", encoding="utf-8"), col) for nom, (_, col) in EXPORTS.items()}


def date_de_coupure(dates: pd.Series, part_test: float) -> pd.Timestamp:
    """Découpage chronologique : apprentissage sur le passé, test sur la période la plus récente."""
    uniques = pd.Series(pd.to_datetime(dates).unique()).sort_values().reset_index(drop=True)
    return uniques.iloc[int(len(uniques) * (1 - part_test))]

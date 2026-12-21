"""Accès aux données : procédures d'export SQL Server, instantané CSV pour le mode hors ligne."""
from __future__ import annotations

import os
from pathlib import Path

import pandas as pd

from .config import BASE_PAR_DEFAUT

# jeu de données -> (procédure d'export, colonnes de dates)
EXPORTS = {
    "sondes":       ("EXEC ia.sp_Export_Sondes", ["date_mesure"]),
    "labo":         ("EXEC ia.sp_Export_Labo", ["date_prelevement"]),
    "exploitation": ("EXEC ia.sp_Export_Exploitation", ["date_exploitation"]),
    "equipements":  ("EXEC ia.sp_Export_Equipements", ["date_mesure"]),
    "evenements":   ("EXEC ia.sp_Export_Evenements", ["date_debut", "debut_passage", "fin_passage"]),
    "signatures":   ("EXEC ia.sp_Export_Signatures", []),
    "reference":    ("EXEC ia.sp_Export_Reference", []),
}
TEXTE = {"point", "type_point", "parametre", "station", "type_ressource", "equipement", "type_equipement", "source",
         "type_source", "type_evenement", "famille", "type_ligne", "code"}


def pilote_odbc() -> str:
    """Choisit le pilote ODBC SQL Server le plus récent installé."""
    import pyodbc
    disponibles = pyodbc.drivers()
    for nom in ("ODBC Driver 18 for SQL Server", "ODBC Driver 17 for SQL Server", "SQL Server"):
        if nom in disponibles:
            return nom
    raise RuntimeError("Aucun pilote ODBC SQL Server trouvé. Installer 'ODBC Driver 18 for SQL Server'.")


def connexion(serveur: str, base: str = BASE_PAR_DEFAUT, utilisateur: str | None = None, pilote: str | None = None,
              autocommit: bool = False):
    import pyodbc
    chaine = (f"DRIVER={{{pilote or pilote_odbc()}}};SERVER={serveur};DATABASE={base};"
              "TrustServerCertificate=yes;Encrypt=no;")
    if utilisateur:  # authentification SQL : mot de passe lu dans l'environnement, jamais en clair dans le code
        chaine += f"UID={utilisateur};PWD={os.environ.get('SQL_PASSWORD', '')};"
    else:
        chaine += "Trusted_Connection=yes;"
    return pyodbc.connect(chaine, autocommit=autocommit)


def typer(df: pd.DataFrame, colonnes_dates: list[str]) -> pd.DataFrame:
    """Decimal (pyodbc) -> float, dates -> datetime64."""
    for c in df.columns:
        if c in colonnes_dates or c in TEXTE:
            continue
        df[c] = pd.to_numeric(df[c], errors="coerce")
    for c in colonnes_dates:
        df[c] = pd.to_datetime(df[c])
    return df.reset_index(drop=True)


def lire_requete(conn, requete: str, *params) -> pd.DataFrame:
    cur = conn.cursor()
    cur.execute(requete, *params)
    colonnes = [c[0] for c in cur.description]
    return pd.DataFrame.from_records([tuple(r) for r in cur.fetchall()], columns=colonnes)


def charger_sql(conn) -> dict[str, pd.DataFrame]:
    return {nom: typer(lire_requete(conn, req), dates) for nom, (req, dates) in EXPORTS.items()}


def sauvegarder_csv(donnees: dict[str, pd.DataFrame], dossier: Path) -> None:
    dossier.mkdir(parents=True, exist_ok=True)
    for nom, df in donnees.items():
        df.to_csv(dossier / f"{nom}.csv", index=False, encoding="utf-8")


def charger_csv(dossier: Path) -> dict[str, pd.DataFrame]:
    manquants = [n for n in EXPORTS if not (dossier / f"{n}.csv").exists()]
    if manquants:
        raise FileNotFoundError(f"Instantané incomplet dans {dossier} : {', '.join(manquants)}. "
                                "Lancer d'abord : py -3.11 -m ia.main --source sql --exporter-csv")
    return {nom: typer(pd.read_csv(dossier / f"{nom}.csv", encoding="utf-8"), dates) for nom, (_, dates) in EXPORTS.items()}


def date_de_coupure(dates: pd.Series, part_test: float) -> pd.Timestamp:
    """Découpage chronologique : apprentissage sur le passé, test sur la période la plus récente."""
    uniques = pd.Series(pd.to_datetime(dates).unique()).sort_values().reset_index(drop=True)
    return uniques.iloc[int(len(uniques) * (1 - part_test))]

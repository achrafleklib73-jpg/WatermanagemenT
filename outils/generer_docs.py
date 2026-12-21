"""Génère la documentation technique à partir du catalogue de SQL Server (toujours à jour).

    py -3.11 outils\\generer_docs.py --serveur "localhost\\SQLEXPRESS"

Produit dans docs/ :
    DICTIONNAIRE_DONNEES.md   toutes les tables et colonnes (types, clés, masquage, tables temporelles)
    MODELE_DONNEES.md         diagramme entité-association (Mermaid) par domaine, issu des clés étrangères
    INVENTAIRE_OBJETS.md      fonctions, vues, triggers, procédures par schéma
"""
from __future__ import annotations

import argparse
import sys
from collections import defaultdict
from datetime import datetime
from pathlib import Path

RACINE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(RACINE))
from ia.donnees import connexion, lire_requete  # noqa: E402

DOCS = RACINE / "docs"
DOMAINES = {
    "ref": "Référentiels (paramètres, normes, classes)", "terrain": "Bassin versant, points de surveillance, sources, graphe",
    "mesure": "Mesures (sondes, laboratoire, météo)", "traitement": "Station de traitement (5.2)",
    "reseau": "Réservoirs, secteurs, réseau", "pilotage": "Alertes, incidents, interventions",
    "ia": "Intelligence artificielle", "audit": "Audit", "secu": "Sécurité", "test": "Tests",
}

REQ_COLONNES = """
SELECT s.name AS schema_nom, t.name AS table_nom,
       IIF(c.name LIKE '$%', LEFT(c.name, LEN(c.name) - 33), c.name) AS colonne,
       TYPE_NAME(c.user_type_id) + CASE WHEN TYPE_NAME(c.user_type_id) IN ('varchar','char','nvarchar','nchar','varbinary')
            THEN '(' + IIF(c.max_length = -1, 'max', CAST(IIF(TYPE_NAME(c.user_type_id) LIKE 'n%', c.max_length / 2, c.max_length) AS VARCHAR(10))) + ')'
            WHEN TYPE_NAME(c.user_type_id) IN ('decimal','numeric') THEN CONCAT('(', c.precision, ',', c.scale, ')')
            WHEN TYPE_NAME(c.user_type_id) = 'datetime2' THEN CONCAT('(', c.scale, ')') ELSE '' END AS type_donnee,
       c.is_nullable AS nullable, c.is_identity AS identite, c.is_computed AS calculee, c.is_masked AS masquee,
       IIF(EXISTS (SELECT 1 FROM sys.index_columns ic JOIN sys.indexes i ON i.object_id = ic.object_id AND i.index_id = ic.index_id
                   WHERE i.is_primary_key = 1 AND ic.object_id = c.object_id AND ic.column_id = c.column_id), 1, 0) AS cle_primaire,
       (SELECT TOP (1) SCHEMA_NAME(tr.schema_id) + '.' + tr.name FROM sys.foreign_key_columns fkc
        JOIN sys.tables tr ON tr.object_id = fkc.referenced_object_id
        WHERE fkc.parent_object_id = c.object_id AND fkc.parent_column_id = c.column_id) AS cle_etrangere_vers,
       t.temporal_type_desc AS type_temporel
FROM sys.tables t JOIN sys.schemas s ON s.schema_id = t.schema_id JOIN sys.columns c ON c.object_id = t.object_id
WHERE t.is_ms_shipped = 0 AND t.temporal_type <> 1 AND c.is_hidden = 0
ORDER BY s.name, t.name, c.column_id"""

REQ_FK = """
SELECT SCHEMA_NAME(tp.schema_id) AS s_enfant, tp.name AS t_enfant, SCHEMA_NAME(tr.schema_id) AS s_parent,
       tr.name AS t_parent, cp.name AS colonne
FROM sys.foreign_keys fk
JOIN sys.foreign_key_columns fkc ON fkc.constraint_object_id = fk.object_id
JOIN sys.tables tp ON tp.object_id = fk.parent_object_id
JOIN sys.tables tr ON tr.object_id = fk.referenced_object_id
JOIN sys.columns cp ON cp.object_id = fkc.parent_object_id AND cp.column_id = fkc.parent_column_id
ORDER BY 1, 2"""

REQ_OBJETS = """
SELECT SCHEMA_NAME(o.schema_id) AS schema_nom, o.name AS nom, o.type_desc AS type_objet,
       CAST(ISNULL(m.definition, '') AS NVARCHAR(MAX)) AS definition
FROM sys.objects o LEFT JOIN sys.sql_modules m ON m.object_id = o.object_id
WHERE o.is_ms_shipped = 0 AND o.type IN ('FN','IF','TF','V','TR','P')
ORDER BY o.type_desc, 1, 2"""

LIBELLES = {"SQL_SCALAR_FUNCTION": "Fonctions scalaires", "SQL_INLINE_TABLE_VALUED_FUNCTION": "Fonctions table (inline)",
            "SQL_TABLE_VALUED_FUNCTION": "Fonctions table (multi-instructions)", "VIEW": "Vues",
            "SQL_TRIGGER": "Triggers", "SQL_STORED_PROCEDURE": "Procédures stockées"}


def entete(titre: str) -> list[str]:
    return [f"# {titre}", "", f"_Généré automatiquement depuis la base le {datetime.now():%d/%m/%Y à %H:%M} "
            "par `outils/generer_docs.py` — ne pas modifier à la main._", ""]


def dictionnaire(cols) -> str:
    l = entete("Dictionnaire de données — SIGIE-Q (partie 5)")
    tables = cols.groupby(["schema_nom", "table_nom"], sort=False)
    l += [f"**{tables.ngroups} tables, {len(cols)} colonnes.**", ""]
    for schema, g_s in cols.groupby("schema_nom", sort=False):
        l += [f"## Schéma `{schema}` — {DOMAINES.get(schema, schema)}", ""]
        for table, g in g_s.groupby("table_nom", sort=False):
            temp = g["type_temporel"].iloc[0]
            l += [f"### `{schema}.{table}`" + (" — table temporelle (historique automatique)" if temp == "SYSTEM_VERSIONED_TEMPORAL_TABLE" else ""), "",
                  "| Colonne | Type | Null | Clé | Particularité |", "|---|---|---|---|---|"]
            for _, c in g.iterrows():
                cle = "PK" if c.cle_primaire else ""
                if isinstance(c.cle_etrangere_vers, str) and c.cle_etrangere_vers:
                    cle = (cle + " " if cle else "") + f"FK → `{c.cle_etrangere_vers}`"
                part = ", ".join(x for x, ok in [("identité", c.identite), ("calculée", c.calculee), ("masquée (DDM)", c.masquee)] if ok)
                l.append(f"| `{c.colonne}` | {c.type_donnee} | {'oui' if c.nullable else 'non'} | {cle} | {part} |")
            l.append("")
    return "\n".join(l)


def modele(cols, fks) -> str:
    l = entete("Modèle de données — SIGIE-Q (partie 5)")
    l += ["Un diagramme par domaine (schéma). Les tables d'autres domaines référencées apparaissent sans attributs.", ""]
    par_schema = defaultdict(list)
    for _, f in fks.iterrows():
        par_schema[f.s_enfant].append(f)
    nom = lambda s, t: f"{s}_{t}"
    for schema, titre in DOMAINES.items():
        g_s = cols[cols.schema_nom == schema]
        if g_s.empty:
            continue
        l += [f"## {titre} (`{schema}`)", "", "```mermaid", "erDiagram"]
        for table, g in g_s.groupby("table_nom", sort=False):
            l.append(f"    {nom(schema, table)} {{")
            for _, c in g.iterrows():
                typ = c.type_donnee.split("(")[0]
                if c.colonne.startswith("$"):
                    continue
                cle = "PK" if c.cle_primaire else ("FK" if isinstance(c.cle_etrangere_vers, str) else "")
                l.append(f"        {typ} {c.colonne} {cle}".rstrip())
            l.append("    }")
        for f in par_schema.get(schema, []):
            l.append(f'    {nom(f.s_parent, f.t_parent)} ||--o{{ {nom(f.s_enfant, f.t_enfant)} : "{f.colonne}"')
        l += ["```", ""]
    return "\n".join(l)


def inventaire(obj) -> str:
    l = entete("Inventaire des objets programmables — SIGIE-Q (partie 5)")
    l += ["| Type | Nombre |", "|---|---|"]
    for t, g in obj.groupby("type_objet"):
        l.append(f"| {LIBELLES.get(t, t)} | {len(g)} |")
    l.append("")
    for t in LIBELLES:
        g = obj[obj.type_objet == t]
        if g.empty:
            continue
        l += [f"## {LIBELLES[t]} ({len(g)})", "", "| Objet | Rôle |", "|---|---|"]
        for _, o in g.iterrows():
            # rôle = premier commentaire « -- » qui précède la création de l'objet dans son code source
            role = next((x.strip("- ").strip() for x in o.definition.splitlines() if x.strip().startswith("--")), "")
            l.append(f"| `{o.schema_nom}.{o.nom}` | {role[:140]} |")
        l.append("")
    return "\n".join(l)


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--serveur", default=r"localhost\SQLEXPRESS")
    p.add_argument("--base", default="QualiteEau")
    a = p.parse_args()
    conn = connexion(a.serveur, a.base)
    cols = lire_requete(conn, REQ_COLONNES)
    fks = lire_requete(conn, REQ_FK)
    obj = lire_requete(conn, REQ_OBJETS)
    conn.close()
    DOCS.mkdir(exist_ok=True)
    (DOCS / "DICTIONNAIRE_DONNEES.md").write_text(dictionnaire(cols), encoding="utf-8")
    (DOCS / "MODELE_DONNEES.md").write_text(modele(cols, fks), encoding="utf-8")
    (DOCS / "INVENTAIRE_OBJETS.md").write_text(inventaire(obj), encoding="utf-8")
    n_tables = cols.groupby(["schema_nom", "table_nom"]).ngroups
    print(f"Documentation générée : {n_tables} tables, {len(cols)} colonnes, {len(fks)} clés étrangères, {len(obj)} objets programmables.")
    return 0


if __name__ == "__main__":
    sys.exit(main())

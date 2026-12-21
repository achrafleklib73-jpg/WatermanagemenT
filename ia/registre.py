"""Écriture dans SQL Server : registre des entraînements, prévisions, scores, traçages et recommandations (lots JSON),
puis rejeu de la chaîne de décision T-SQL sur la période de test."""
from __future__ import annotations

import json
import math

import numpy as np

from .taches import ResultatTache

TAILLE_LOT = 500


def _json(obj) -> str:
    def conv(o):
        if isinstance(o, np.integer):
            return int(o)
        if isinstance(o, np.floating):
            return float(o)
        if isinstance(o, np.bool_):
            return bool(o)
        return str(o)
    return json.dumps(obj, ensure_ascii=False, default=conv)


def _propre(v):
    """NaN / infini -> null : json.dumps écrirait « NaN », qui n'est pas du JSON valide."""
    if isinstance(v, (float, np.floating)) and not math.isfinite(float(v)):
        return None
    if isinstance(v, dict):
        return {k: _propre(x) for k, x in v.items()}
    return v


def _envoyer_lots(cur, procedure: str, lignes: list[dict], id_entrainement: int) -> int:
    total = 0
    for i in range(0, len(lignes), TAILLE_LOT):
        lot = [{**{k: _propre(v) for k, v in ligne.items()}, "id_entrainement": id_entrainement} for ligne in lignes[i:i + TAILLE_LOT]]
        cur.execute(f"SET NOCOUNT ON; EXEC {procedure} @json = ?", _json(lot))
        total += int(cur.fetchone()[0])
    return total


def enregistrer(conn, r: ResultatTache) -> dict:
    cur = conn.cursor()
    cur.execute("""SET NOCOUNT ON;
        DECLARE @id INT;
        EXEC ia.sp_EnregistrerEntrainement @code_modele = ?, @duree_s = ?, @nb_epoques = ?, @nb_app = ?, @nb_test = ?,
             @hyperparametres = ?, @metriques = ?, @fichier_modele = ?, @en_production = ?, @id_entrainement = @id OUTPUT;
        SELECT @id;""",
                r.code_modele, r.duree_s, r.nb_epoques, r.nb_app, r.nb_test,
                _json(r.hyperparametres), _json(_propre(r.metriques)), r.fichier_modele, int(r.en_production))
    id_entr = int(cur.fetchone()[0])
    ecrit = {"id_entrainement": id_entr}
    for cle, procedure, lignes in (("previsions", "ia.sp_EnregistrerPrevisions", r.previsions),
                                   ("scores", "ia.sp_EnregistrerScoresAnomalie", r.scores),
                                   ("tracages", "ia.sp_EnregistrerTracage", r.tracages),
                                   ("recommandations", "ia.sp_EnregistrerRecommandations", r.recommandations)):
        if lignes:
            ecrit[cle] = _envoyer_lots(cur, procedure, lignes, id_entr)
    conn.commit()
    return ecrit


def rejouer(conn, debut, fin) -> tuple:
    """Referme la boucle : la chaîne T-SQL (détection, traçage, propagation, alertes, interventions, maintenance,
    anticipation de l'eau brute) est rejouée jour par jour sur la période de test avec les sorties de l'IA."""
    cur = conn.cursor()
    cur.execute("SET NOCOUNT ON; EXEC ia.sp_RejouerDetection @debut = ?, @fin = ?;", debut, fin)
    ligne = tuple(cur.fetchone())
    conn.commit()
    return ligne

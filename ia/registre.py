"""Écriture dans SQL Server : registre des entraînements, prévisions et scores (lots JSON)."""
from __future__ import annotations

import json
import math

import numpy as np

from .taches import ResultatTache

TAILLE_LOT = 500


def _json(obj) -> str:
    def conv(o):
        if isinstance(o, (np.integer,)):
            return int(o)
        if isinstance(o, (np.floating,)):
            return float(o)
        if isinstance(o, np.bool_):
            return bool(o)
        return str(o)
    return json.dumps(obj, ensure_ascii=False, default=conv)


def _envoyer_lots(cur, procedure: str, lignes: list[dict], id_entrainement: int) -> int:
    total = 0
    for i in range(0, len(lignes), TAILLE_LOT):
        # NaN / infini -> null : json.dumps écrirait « NaN », qui n'est pas du JSON valide
        lot = [{**{k: (None if isinstance(v, float) and not math.isfinite(v) else v) for k, v in l.items()},
                "id_entrainement": id_entrainement} for l in lignes[i:i + TAILLE_LOT]]
        cur.execute(f"EXEC {procedure} @json = ?", _json(lot))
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
                _json(r.hyperparametres), _json(r.metriques), r.fichier_modele, int(r.en_production))
    id_entr = int(cur.fetchone()[0])
    n_prev = _envoyer_lots(cur, "ia.sp_EnregistrerPrevisions", r.previsions, id_entr) if r.previsions else 0
    n_scores = _envoyer_lots(cur, "ia.sp_EnregistrerScoresAnomalie", r.scores, id_entr) if r.scores else 0
    n_ab = _envoyer_lots(cur, "ia.sp_EnregistrerScoresAbonnes", r.scores_abonnes, id_entr) if r.scores_abonnes else 0
    conn.commit()
    return {"id_entrainement": id_entr, "previsions": n_prev, "scores": n_scores + n_ab}


def traitement_quotidien(conn) -> list[tuple]:
    """Referme la boucle : les sorties de l'IA deviennent alertes, interventions et plans de dessalement."""
    cur = conn.cursor()
    cur.execute("SET NOCOUNT ON; EXEC pilotage.sp_TraitementQuotidien @afficher = 1;")
    lignes = [tuple(x) for x in cur.fetchall()]
    conn.commit()
    return lignes

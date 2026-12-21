"""Une tâche = un problème métier, un modèle, ses références de comparaison et ses sorties pour la base."""
from __future__ import annotations

from dataclasses import dataclass, field


@dataclass
class ResultatTache:
    code_modele: str                     # clé du registre ia.Modele
    hyperparametres: dict
    metriques: dict                      # contient metrique_principale, valeur_modele, reference, valeur_reference, verdict
    duree_s: float
    nb_epoques: int | None
    nb_app: int
    nb_test: int
    fichier_modele: str | None = None
    previsions: list[dict] = field(default_factory=list)   # lignes pour ia.Prevision
    scores: list[dict] = field(default_factory=list)       # lignes pour ia.Score_Anomalie
    graphiques: list[str] = field(default_factory=list)
    historique: dict | None = None
    en_production: bool = True
    scores_abonnes: list[dict] = field(default_factory=list)  # lignes pour ia.Score_Abonne

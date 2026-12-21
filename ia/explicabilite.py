"""Explicabilité : importance des variables par PERMUTATION (indépendante du modèle).

On mélange une variable (ou un groupe de colonnes : les 3 colonnes d'un type de zone, le sinus et
le cosinus du jour...) sur le jeu de TEST et on mesure combien l'erreur se dégrade. Une variable
dont le mélange ne change rien n'est pas utilisée par le modèle. L'explicabilité est citée comme
un défi ouvert du Deep Learning appliqué à l'eau (Fu et al., Water Research, 2022)."""
from __future__ import annotations

from typing import Callable

import numpy as np

from .config import GRAINE


def importance_permutation(predire: Callable[[np.ndarray], np.ndarray], X: np.ndarray, y: np.ndarray,
                           erreur: Callable[[np.ndarray, np.ndarray], float], groupes: dict[str, list[int]],
                           repetitions: int = 3) -> dict[str, float]:
    """Hausse moyenne de l'erreur quand on mélange chaque groupe de colonnes (plus c'est grand, plus c'est utile)."""
    rng = np.random.default_rng(GRAINE)
    base = erreur(y, predire(X))
    resultat = {}
    for nom, colonnes in groupes.items():
        hausses = []
        for _ in range(repetitions):
            Xp = X.copy()
            ordre = rng.permutation(len(X))
            Xp[:, colonnes] = X[ordre][:, colonnes]          # même permutation pour tout le groupe
            hausses.append(erreur(y, predire(Xp)) - base)
        resultat[nom] = round(float(np.mean(hausses)), 5)
    return dict(sorted(resultat.items(), key=lambda kv: -kv[1]))


def groupes_par_prefixe(colonnes: list[str], regles: dict[str, tuple[str, ...]]) -> dict[str, list[int]]:
    """Regroupe des colonnes : {"jour de la semaine": ("jour_", "week_end")} -> indices correspondants.
    Les colonnes non couvertes forment chacune leur propre groupe."""
    groupes, prises = {}, set()
    for nom, prefixes in regles.items():
        idx = [i for i, c in enumerate(colonnes) if c.startswith(prefixes)]
        if idx:
            groupes[nom] = idx
            prises.update(idx)
    for i, c in enumerate(colonnes):
        if i not in prises:
            groupes[c] = [i]
    return groupes

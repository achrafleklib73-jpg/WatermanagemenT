"""Graphiques du rapport : une seule échelle par graphique, traits fins, grille discrète,
palette validée pour le daltonisme, légende systématique dès deux séries."""
from __future__ import annotations

from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import numpy as np  # noqa: E402

from .config import COULEURS as C  # noqa: E402

plt.rcParams.update({
    "figure.facecolor": C["surface"], "axes.facecolor": C["surface"], "savefig.facecolor": C["surface"],
    "font.family": ["Segoe UI", "DejaVu Sans"], "font.size": 10,
    "text.color": C["encre"], "axes.labelcolor": C["encre_secondaire"], "axes.titlecolor": C["encre"],
    "axes.titlesize": 12, "axes.titleweight": "bold", "axes.titlelocation": "left",
    "xtick.color": C["encre_discrete"], "ytick.color": C["encre_discrete"],
    "axes.edgecolor": C["axe"], "axes.grid": True, "axes.axisbelow": True,
    "grid.color": C["grille"], "grid.linewidth": 0.6,
    "axes.spines.top": False, "axes.spines.right": False,
    "lines.linewidth": 1.8, "legend.frameon": False, "legend.fontsize": 9,
})
SERIES = [C["serie_1"], C["serie_2"], C["serie_3"], C["serie_4"]]


def sauver(fig, dossier: Path, nom: str) -> str:
    dossier.mkdir(parents=True, exist_ok=True)
    chemin = dossier / nom
    fig.tight_layout()
    fig.savefig(chemin, dpi=140)
    plt.close(fig)
    return str(chemin)


def reel_vs_prevu(dates, reel, prevus: dict, titre: str, unite: str, dossier: Path, nom: str, seuil: float | None = None) -> str:
    """Réel et une ou plusieurs prévisions (dict libellé -> série)."""
    fig, ax = plt.subplots(figsize=(11, 3.8))
    ax.plot(dates, reel, color=C["encre_secondaire"], linewidth=1.4, label="Mesuré")
    for (lib, v), coul in zip(prevus.items(), SERIES):
        ax.plot(dates, v, color=coul, linewidth=1.5, label=lib)
    if seuil is not None:
        ax.axhline(seuil, color=C["critique"], linewidth=1, linestyle="--", label=f"Seuil ({seuil:g})")
    ax.set_title(titre)
    ax.set_ylabel(unite)
    ax.legend(loc="upper left", ncols=4)
    return sauver(fig, dossier, nom)


def comparaison_methodes(noms: list[str], valeurs: list[float], titre: str, unite: str, dossier: Path, nom: str,
                         plus_grand_meilleur: bool = False) -> str:
    """Barres horizontales : la méthode proposée (première) en couleur, les références en gris."""
    fig, ax = plt.subplots(figsize=(8, 0.6 * len(noms) + 1.3))
    couleurs = [C["serie_1"]] + [C["axe"]] * (len(noms) - 1)
    barres = ax.barh(noms[::-1], valeurs[::-1], color=couleurs[::-1], height=0.55)
    for b, v in zip(barres, valeurs[::-1]):
        ax.text(b.get_width(), b.get_y() + b.get_height() / 2, f"  {v:.3g}", va="center", color=C["encre_secondaire"], fontsize=9)
    ax.set_title(titre)
    ax.set_xlabel(unite + ("  (plus grand = meilleur)" if plus_grand_meilleur else "  (plus petit = meilleur)"))
    ax.grid(axis="y", visible=False)
    ax.set_xlim(0, max(valeurs) * 1.2 if max(valeurs) > 0 else 1)
    return sauver(fig, dossier, nom)


def courbes_apprentissage(historiques: dict, dossier: Path, nom: str) -> str:
    fig, axes = plt.subplots(2, (len(historiques) + 1) // 2, figsize=(3.4 * ((len(historiques) + 1) // 2), 5.6))
    axes = np.atleast_1d(axes).ravel()
    for ax, (titre, h) in zip(axes, historiques.items()):
        ax.plot(h["loss"], color=C["serie_1"], label="apprentissage")
        ax.plot(h["val_loss"], color=C["serie_2"], label="validation")
        ax.set_title(titre, fontsize=10)
        ax.set_xlabel("époque")
        ax.set_yscale("log")
    for ax in axes[len(historiques):]:
        ax.set_visible(False)
    axes[0].legend()
    axes[0].set_ylabel("perte (log)")
    return sauver(fig, dossier, nom)


def erreurs_par_horizon(series: dict, titre: str, unite: str, dossier: Path, nom: str) -> str:
    fig, ax = plt.subplots(figsize=(7.5, 3.6))
    n = len(next(iter(series.values())))
    for (lib, valeurs), coul in zip(series.items(), SERIES):
        ax.plot(range(1, n + 1), valeurs, color=coul, marker="o", markersize=5, label=lib)
    ax.set_xticks(range(1, n + 1), [f"J+{h}" for h in range(1, n + 1)])
    ax.set_title(titre)
    ax.set_ylabel(unite)
    ax.legend()
    return sauver(fig, dossier, nom)


def importance(importances: dict, titre: str, unite: str, dossier: Path, nom: str) -> str:
    items = sorted(importances.items(), key=lambda kv: kv[1])
    fig, ax = plt.subplots(figsize=(8, 0.42 * len(items) + 1.3))
    barres = ax.barh([k for k, _ in items], [max(v, 0) for _, v in items], color=C["serie_1"], height=0.6)
    for b, (_, v) in zip(barres, items):
        ax.text(b.get_width(), b.get_y() + b.get_height() / 2, f"  {v:.3g}", va="center", color=C["encre_secondaire"], fontsize=9)
    ax.set_title(titre)
    ax.set_xlabel(unite)
    ax.grid(axis="y", visible=False)
    return sauver(fig, dossier, nom)


def chronologie_anomalies(dates, score, seuil: float, fenetres: list, titre: str, dossier: Path, nom: str,
                          libelle_fenetre: str = "Événement réel", pannes: list | None = None) -> str:
    """Score d'anomalie dans le temps, seuil, et fenêtres de vérité terrain (pollution ou dégradation)."""
    fig, ax = plt.subplots(figsize=(11, 3.6))
    for i, (debut, fin) in enumerate(fenetres):
        ax.axvspan(debut, fin, color=C["critique"], alpha=0.12, linewidth=0, label=libelle_fenetre if i == 0 else None)
    ax.plot(dates, score, color=C["serie_1"], linewidth=1.2, label="Score IA")
    ax.axhline(seuil, color=C["encre"], linewidth=1, linestyle="--", label="Seuil")
    for i, d in enumerate(pannes or []):
        ax.axvline(d, color=C["critique"], linewidth=1.4, label="Panne" if i == 0 else None)
    ax.set_yscale("symlog", linthresh=1)
    ax.set_title(titre)
    ax.set_ylabel("score / seuil")
    ax.legend(loc="upper left", ncols=4)
    return sauver(fig, dossier, nom)


def matrice_confusion(m, etiquettes: list[str], titre: str, dossier: Path, nom: str) -> str:
    m = np.asarray(m)
    taille = max(4.2, 0.75 * len(etiquettes) + 1.8)
    fig, ax = plt.subplots(figsize=(taille + 0.8, taille))
    ax.imshow(m, cmap=matplotlib.colors.LinearSegmentedColormap.from_list("b", ["#f2f6fc", "#184f95"]))
    ax.grid(False)
    ax.set_xticks(range(len(etiquettes)), etiquettes, rotation=35, ha="right")
    ax.set_yticks(range(len(etiquettes)), etiquettes)
    ax.set_xlabel("prédiction")
    ax.set_ylabel("réalité")
    seuil = m.max() / 2 if m.max() else 1
    for i in range(m.shape[0]):
        for j in range(m.shape[1]):
            if m[i, j]:
                ax.text(j, i, str(int(m[i, j])), ha="center", va="center", fontsize=11,
                        color="#ffffff" if m[i, j] > seuil else C["encre"])
    ax.set_title(titre)
    return sauver(fig, dossier, nom)


def courbes_roc(courbes: dict, titre: str, dossier: Path, nom: str) -> str:
    fig, ax = plt.subplots(figsize=(5.6, 5))
    for (lib, (fpr, tpr, auc)), coul in zip(courbes.items(), SERIES):
        ax.plot(fpr, tpr, color=coul, label=f"{lib} (AUC {auc:.3f})")
    ax.plot([0, 1], [0, 1], color=C["axe"], linewidth=1, linestyle=":")
    ax.set_title(titre)
    ax.set_xlabel("taux de fausses alertes")
    ax.set_ylabel("taux de détection")
    ax.legend(loc="lower right")
    return sauver(fig, dossier, nom)


def barres_groupees(categories: list[str], series: dict, titre: str, unite: str, dossier: Path, nom: str) -> str:
    """Barres verticales groupées (ex. coût par jour type pour opérateur / règle / IA)."""
    fig, ax = plt.subplots(figsize=(9, 3.8))
    x = np.arange(len(categories))
    largeur = 0.8 / len(series)
    for k, ((lib, v), coul) in enumerate(zip(series.items(), SERIES)):
        b = ax.bar(x + (k - (len(series) - 1) / 2) * largeur, v, largeur * 0.92, color=coul, label=lib)
        ax.bar_label(b, fmt="%.3g", fontsize=8, color=C["encre_secondaire"], padding=2)
    ax.set_xticks(x, categories)
    ax.set_title(titre)
    ax.set_ylabel(unite)
    ax.grid(axis="x", visible=False)
    ax.legend(ncols=len(series))
    return sauver(fig, dossier, nom)

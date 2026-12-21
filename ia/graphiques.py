"""Graphiques du rapport : une seule échelle par graphique, traits fins, grille discrète,
palette validée pour le daltonisme, légende systématique dès deux séries."""
from __future__ import annotations

from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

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


def sauver(fig, dossier: Path, nom: str) -> str:
    chemin = dossier / nom
    fig.tight_layout()
    fig.savefig(chemin, dpi=140)
    plt.close(fig)
    return str(chemin)


def reel_vs_prevu(dates, reel, prevu, titre: str, unite: str, dossier: Path, nom: str, bande=None) -> str:
    fig, ax = plt.subplots(figsize=(11, 4))
    if bande is not None:
        ax.fill_between(dates, bande[0], bande[1], color=C["serie_2"], alpha=0.12, linewidth=0, label="Intervalle 90 %")
    ax.plot(dates, reel, color=C["serie_1"], label="Réel")
    ax.plot(dates, prevu, color=C["serie_2"], label="Réseau de neurones")
    ax.set_title(titre)
    ax.set_ylabel(unite)
    ax.legend(loc="upper left", ncols=3)
    return sauver(fig, dossier, nom)


def comparaison_methodes(noms: list[str], valeurs: list[float], titre: str, unite: str, dossier: Path, nom: str) -> str:
    """Barres horizontales : la méthode retenue (première) en couleur, les références en gris."""
    fig, ax = plt.subplots(figsize=(8, 0.6 * len(noms) + 1.2))
    couleurs = [C["serie_1"]] + [C["axe"]] * (len(noms) - 1)
    barres = ax.barh(noms[::-1], valeurs[::-1], color=couleurs[::-1], height=0.55)
    for b, v in zip(barres, valeurs[::-1]):
        ax.text(b.get_width(), b.get_y() + b.get_height() / 2, f"  {v:.2f}", va="center",
                color=C["encre_secondaire"], fontsize=9)
    ax.set_title(titre)
    ax.set_xlabel(unite)
    ax.grid(axis="y", visible=False)
    ax.set_xlim(0, max(valeurs) * 1.18)
    return sauver(fig, dossier, nom)


def courbes_apprentissage(historiques: dict, dossier: Path, nom: str) -> str:
    import numpy as np
    fig, axes = plt.subplots(1, len(historiques), figsize=(4.2 * len(historiques), 3.4))
    axes = np.atleast_1d(axes)
    for ax, (titre, h) in zip(axes, historiques.items()):
        ax.plot(h["loss"], color=C["serie_1"], label="apprentissage")
        ax.plot(h["val_loss"], color=C["serie_2"], label="validation")
        ax.set_title(titre, fontsize=10)
        ax.set_xlabel("époque")
        ax.set_yscale("log")
        ax.legend()
    axes[0].set_ylabel("perte (échelle log)")
    return sauver(fig, dossier, nom)


def chronologie_fuites(dates, ratio, periodes_fuite, anomalies, titre: str, dossier: Path, nom: str) -> str:
    fig, ax = plt.subplots(figsize=(11, 3.8))
    for i, (debut, fin) in enumerate(periodes_fuite):
        ax.axvspan(debut, fin, color=C["critique"], alpha=0.10, linewidth=0, label="Fuite réelle (terrain)" if i == 0 else None)
    ax.plot(dates, ratio, color=C["serie_1"], linewidth=1.4, label="Débit de nuit / référence")
    ax.scatter(dates[anomalies], ratio[anomalies], s=22, color=C["serie_2"], zorder=3,
               edgecolors=C["surface"], linewidths=1.5, label="Jour signalé par l'IA")
    ax.set_title(titre)
    ax.set_ylabel("ratio")
    ax.legend(loc="upper left", ncols=3)
    return sauver(fig, dossier, nom)


def distribution_erreurs(err_normal, err_fuite, seuil: float, dossier: Path, nom: str) -> str:
    fig, ax = plt.subplots(figsize=(8, 3.6))
    bornes = dict(bins=60, alpha=0.75, linewidth=0)
    ax.hist(err_normal, color=C["serie_1"], label="Jours normaux", density=True, **bornes)
    ax.hist(err_fuite, color=C["serie_2"], label="Jours avec fuite", density=True, **bornes)
    ax.axvline(seuil, color=C["encre"], linewidth=1.2, linestyle="--", label=f"Seuil ({seuil:.4f})")
    ax.set_xscale("log")
    ax.set_title("Score d'écart au comportement normal (période de test)")
    ax.set_xlabel("score (échelle log)")
    ax.legend()
    return sauver(fig, dossier, nom)


def courbes_roc(courbes: dict, point_regle, dossier: Path, nom: str) -> str:
    fig, ax = plt.subplots(figsize=(5.6, 5))
    couleurs = [C["serie_1"], C["serie_2"]]
    for (lib, (fpr, tpr, auc)), coul in zip(courbes.items(), couleurs):
        ax.plot(fpr, tpr, color=coul, label=f"{lib} (AUC {auc:.3f})")
    if point_regle is not None:
        ax.scatter([point_regle[0]], [point_regle[1]], s=60, color=C["serie_3"], zorder=3,
                   edgecolors=C["surface"], linewidths=2, label="Règle métier (chlore / turbidité)")
    ax.plot([0, 1], [0, 1], color=C["axe"], linewidth=1, linestyle=":")
    ax.set_title("Risque de contamination : courbes ROC")
    ax.set_xlabel("taux de fausses alertes")
    ax.set_ylabel("taux de contaminations détectées")
    ax.legend(loc="lower right")
    return sauver(fig, dossier, nom)


def matrice_confusion(m, dossier: Path, nom: str) -> str:
    import numpy as np
    fig, ax = plt.subplots(figsize=(4.6, 4))
    ax.imshow(m, cmap=matplotlib.colors.LinearSegmentedColormap.from_list("b", ["#cde2fb", "#184f95"]))
    ax.grid(False)
    etiquettes = ["Saine", "Contaminée"]
    ax.set_xticks([0, 1], etiquettes)
    ax.set_yticks([0, 1], etiquettes)
    ax.set_xlabel("prédiction")
    ax.set_ylabel("réalité (laboratoire)")
    seuil = m.max() / 2
    for i in range(2):
        for j in range(2):
            ax.text(j, i, str(int(m[i, j])), ha="center", va="center", fontsize=13,
                    color="#ffffff" if m[i, j] > seuil else C["encre"])
    ax.set_title("Matrice de confusion (test)")
    return sauver(fig, dossier, nom)


def eventail(dates_hist, hist, dates_prev, q10, q50, q90, titre: str, unite: str, dossier: Path, nom: str) -> str:
    """Graphique en éventail : historique récent puis prévision médiane et intervalle 10-90 %."""
    fig, ax = plt.subplots(figsize=(11, 4))
    ax.plot(dates_hist, hist, color=C["serie_1"], label="Réel")
    ax.fill_between(dates_prev, q10, q90, color=C["serie_2"], alpha=0.18, linewidth=0, label="Intervalle 10-90 %")
    ax.plot(dates_prev, q50, color=C["serie_2"], marker="o", markersize=4, label="Médiane prévue")
    ax.axvline(dates_hist.iloc[-1] if hasattr(dates_hist, "iloc") else dates_hist[-1], color=C["axe"], linewidth=1, linestyle=":")
    ax.set_title(titre)
    ax.set_ylabel(unite)
    ax.legend(loc="upper left", ncols=3)
    return sauver(fig, dossier, nom)


def erreurs_par_horizon(series: dict, titre: str, dossier: Path, nom: str) -> str:
    """Une courbe par méthode : erreur (MAPE) selon l'horizon de prévision."""
    fig, ax = plt.subplots(figsize=(8, 3.8))
    couleurs = [C["serie_1"], C["serie_2"], C["serie_3"], C["serie_4"]]
    for (lib, valeurs), coul in zip(series.items(), couleurs):
        ax.plot(range(1, len(valeurs) + 1), valeurs, color=coul, marker="o", markersize=5, label=lib)
    ax.set_xticks(range(1, len(next(iter(series.values()))) + 1), [f"J+{h}" for h in range(1, len(next(iter(series.values()))) + 1)])
    ax.set_title(titre)
    ax.set_ylabel("MAPE (%)")
    ax.legend()
    return sauver(fig, dossier, nom)


def importance(importances: dict, titre: str, unite: str, dossier: Path, nom: str) -> str:
    """Importance par permutation : barres horizontales triées, une seule couleur."""
    items = sorted(importances.items(), key=lambda kv: kv[1])
    fig, ax = plt.subplots(figsize=(8, 0.42 * len(items) + 1.3))
    barres = ax.barh([k for k, _ in items], [max(v, 0) for _, v in items], color=C["serie_1"], height=0.6)
    for b, (_, v) in zip(barres, items):
        ax.text(b.get_width(), b.get_y() + b.get_height() / 2, f"  {v:.3g}", va="center", color=C["encre_secondaire"], fontsize=9)
    ax.set_title(titre)
    ax.set_xlabel(unite)
    ax.grid(axis="y", visible=False)
    return sauver(fig, dossier, nom)


def profils_abonnes(exemples: list, dossier: Path, nom: str) -> str:
    """Petits multiples : profil mensuel réel et reconstruit, un panneau par type de comportement."""
    import numpy as np
    fig, axes = plt.subplots(1, len(exemples), figsize=(3.6 * len(exemples), 3.2), sharey=True)
    for ax, (titre, reel, recon, score) in zip(np.atleast_1d(axes), exemples):
        x = range(1, len(reel) + 1)
        ax.plot(x, reel, color=C["serie_1"], label="Profil facturé")
        ax.plot(x, recon, color=C["serie_2"], linestyle="--", label="Reconstruit (normal)")
        ax.set_title(f"{titre}\nscore {score:.2f}", fontsize=10)
        ax.set_xlabel("mois")
    np.atleast_1d(axes)[0].set_ylabel("conso / consommation de référence")
    np.atleast_1d(axes)[0].legend(loc="upper left", fontsize=8)
    return sauver(fig, dossier, nom)

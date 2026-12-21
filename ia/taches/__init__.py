"""Tâches d'IA de la partie 5. Chaque tâche reçoit les exports SQL et renvoie un ResultatTache
(métriques comparées à une référence honnête + ce qu'il faut réécrire dans la base)."""
from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np
import pandas as pd

from ..config import GRANDEURS_SONDE, PART_TEST, PART_VALIDATION, POINTS_SONDES


@dataclass
class ResultatTache:
    code_modele: str
    hyperparametres: dict
    metriques: dict
    duree_s: float = 0.0
    nb_epoques: int = 0
    nb_app: int = 0
    nb_test: int = 0
    fichier_modele: str | None = None
    en_production: bool = True
    previsions: list = field(default_factory=list)       # -> ia.sp_EnregistrerPrevisions
    scores: list = field(default_factory=list)           # -> ia.sp_EnregistrerScoresAnomalie
    tracages: list = field(default_factory=list)         # -> ia.sp_EnregistrerTracage
    recommandations: list = field(default_factory=list)  # -> ia.sp_EnregistrerRecommandations
    graphiques: list = field(default_factory=list)
    historique: dict | None = None


# ----------------------------------------------------------------------------- découpage chronologique
def bornes_temporelles(dates: pd.Series, part_test: float = PART_TEST, part_val: float = PART_VALIDATION):
    """(début validation, début test) : apprentissage < validation < test, sans mélange du futur dans le passé."""
    uniques = np.sort(pd.to_datetime(pd.Series(dates).unique()))
    n = len(uniques)
    debut_test = pd.Timestamp(uniques[int(n * (1 - part_test))])
    debut_val = pd.Timestamp(uniques[int(n * (1 - part_test - part_val))])
    return debut_val, debut_test


# ----------------------------------------------------------------------------- mise en forme des sondes
def tableau_sondes(sondes: pd.DataFrame, grandeurs=GRANDEURS_SONDE + ["temperature_c", "chlorophylle_ug_l", "phycocyanine_ug_l"],
                   points=POINTS_SONDES) -> pd.DataFrame:
    """Format large : index = date, colonnes = (point, grandeur). Les trous restants sont comblés vers l'avant."""
    s = sondes[sondes["point"].isin(points)]
    large = s.pivot_table(index="date_mesure", columns="point", values=grandeurs)
    large = large.swaplevel(axis=1).sort_index(axis=1)
    large = large.reindex(pd.date_range(large.index.min(), large.index.max(), freq="D"))
    return large.ffill().bfill()


def meteo(sondes: pd.DataFrame) -> pd.DataFrame:
    """Météo et calendrier (identiques pour tous les points) avec cumuls de pluie."""
    m = (sondes.drop_duplicates("date_mesure").set_index("date_mesure")
         [["pluie_mm", "temperature_air_c", "ensoleillement_h", "campagne_sucriere", "periode_fertilisation", "jour_annee"]]
         .sort_index())
    m = m.reindex(pd.date_range(m.index.min(), m.index.max(), freq="D")).ffill()
    m["pluie_3j"] = m["pluie_mm"].rolling(3, min_periods=1).sum()
    m["pluie_7j"] = m["pluie_mm"].rolling(7, min_periods=1).sum()
    # indices de pluie antécédente (API, hydrologie classique) : ruissellement rapide (oued) et lent (retenue)
    m["api_rapide"] = m["pluie_mm"].ewm(alpha=0.4, adjust=False).mean() / 0.4
    m["api_lent"] = m["pluie_mm"].ewm(alpha=0.1, adjust=False).mean() / 0.5
    m["temp_air_7j"] = m["temperature_air_c"].rolling(7, min_periods=1).mean()
    m["saison_sin"] = np.sin(2 * np.pi * m["jour_annee"] / 365.25)
    m["saison_cos"] = np.cos(2 * np.pi * m["jour_annee"] / 365.25)
    return m


def fenetres(X: np.ndarray, Y: np.ndarray, longueur: int, horizon_max: int):
    """Échantillons (t) : entrée X[t-longueur+1 .. t], cible Y[t+1 .. t+horizon_max]. Renvoie aussi l'indice t."""
    xs, ys, idx = [], [], []
    for t in range(longueur - 1, len(X) - horizon_max):
        xs.append(X[t - longueur + 1:t + 1])
        ys.append(Y[t + 1:t + 1 + horizon_max])
        idx.append(t)
    return np.asarray(xs, dtype="float32"), np.asarray(ys, dtype="float32"), np.asarray(idx)


class Normaliseur:
    """Centrage-réduction appris sur l'apprentissage seulement (pas de fuite d'information du test)."""

    def __init__(self, robuste: bool = False):
        self.robuste = robuste

    def ajuster(self, X):
        X = np.asarray(X, dtype="float64")
        axes = tuple(range(X.ndim - 1))
        if self.robuste:
            self.centre = np.median(X, axis=axes)
            q75, q25 = np.percentile(X, [75, 25], axis=axes)
            self.echelle = np.where((q75 - q25) > 1e-9, (q75 - q25) / 1.349, 1.0)
        else:
            self.centre = X.mean(axis=axes)
            self.echelle = np.where(X.std(axis=axes) > 1e-9, X.std(axis=axes), 1.0)
        return self

    def transformer(self, X):
        return ((np.asarray(X, dtype="float64") - self.centre) / self.echelle).astype("float32")

    def inverser(self, X):
        return np.asarray(X, dtype="float64") * self.echelle + self.centre


def sauver_modele(modele, dossier, code: str) -> str:
    """Enregistre le modèle Keras dans ia/resultats/modeles et renvoie le chemin relatif au projet."""
    chemin = dossier / "modeles" / f"{code.lower()}.keras"
    chemin.parent.mkdir(parents=True, exist_ok=True)
    modele.save(chemin)
    return chemin.relative_to(dossier.parent.parent).as_posix()


# ----------------------------------------------------------------------------- métriques
def mae(a, b) -> float:
    return float(np.mean(np.abs(np.asarray(a) - np.asarray(b))))


def rmse(a, b) -> float:
    return float(np.sqrt(np.mean((np.asarray(a) - np.asarray(b)) ** 2)))


def verdict(modele: float, reference: float, plus_petit_meilleur: bool = True, nom_ref: str = "la référence") -> str:
    """Phrase honnête : gain relatif, ou constat que le modèle ne bat pas la référence."""
    if not np.isfinite(modele) or not np.isfinite(reference) or reference == 0:
        return "Comparaison impossible"
    gain = (reference - modele) / abs(reference) if plus_petit_meilleur else (modele - reference) / abs(reference)
    if gain > 0.02:
        return f"Meilleur que {nom_ref} ({gain:+.0%})"
    if gain > -0.02:
        return f"Équivalent à {nom_ref} ({gain:+.0%})"
    return f"Moins bon que {nom_ref} ({gain:+.0%}) : la référence reste préférable"


def compte_evenements(detections: pd.DataFrame, fenetres_vraies: pd.DataFrame, cle_point: str = "point") -> dict:
    """Évaluation par épisode : un épisode est détecté si au moins une détection tombe dans sa fenêtre de passage
    au même point ; une détection hors de toute fenêtre est une fausse alerte."""
    det = detections.copy()
    det["vraie"] = False
    episodes_vus = set()
    for i, d in det.iterrows():
        f = fenetres_vraies[(fenetres_vraies[cle_point] == d[cle_point]) &
                            (fenetres_vraies["debut_passage"] <= d["date"]) & (fenetres_vraies["fin_passage"] + pd.Timedelta(days=1) >= d["date"])]
        if len(f):
            det.at[i, "vraie"] = True
            episodes_vus.update(f["id_evenement"].tolist())
    episodes = fenetres_vraies["id_evenement"].nunique()
    vp = int(det["vraie"].sum())
    return dict(episodes=int(episodes), episodes_detectes=len(episodes_vus),
                rappel=len(episodes_vus) / episodes if episodes else float("nan"),
                detections=int(len(det)), fausses_alertes=int(len(det) - vp),
                precision=vp / len(det) if len(det) else float("nan"))


def dedoublonner(detections: pd.DataFrame, jours: int = 3) -> pd.DataFrame:
    """Comme pilotage.sp_DetecterPollutions : pas de nouvelle détection au même point dans les 3 jours suivant la précédente."""
    garde, dernier = [], {}
    for i, d in detections.sort_values("date").iterrows():
        p = d["point"]
        if p in dernier and (d["date"] - dernier[p]).days <= jours:
            continue
        dernier[p] = d["date"]
        garde.append(i)
    return detections.loc[garde]

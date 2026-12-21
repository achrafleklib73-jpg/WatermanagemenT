"""Tâche 6 — compteurs anormaux (pertes APPARENTES) : autoencodeur sur 24 mois de factures.

Ici l'autoencodeur est le bon outil (contrairement aux fuites de réseau) : un profil NORMAL suit la
saisonnalité de son secteur ; un compteur bloqué, une fraude ou une fuite chez l'abonné provoque une
RUPTURE de forme au milieu des 24 mois, que le goulot (4 neurones) ne sait pas reconstruire.
État de l'art : autoencodeurs LSTM sur télérelève (Windhoek, 2024), autoencodeurs CNN-LSTM pour
les pertes non techniques en électricité ; revue de 32 articles sur la télérelève de l'eau (2016-2023).

Sorties : un score par abonné, l'anomalie la plus probable (forme de l'écart), l'enjeu financier
annuel (pour prioriser les contrôles) et une typologie de consommation (k-means sur l'espace latent)."""
from __future__ import annotations

import time
from pathlib import Path

import numpy as np
import pandas as pd
from sklearn.cluster import KMeans
from sklearn.metrics import f1_score, precision_score, recall_score, roc_auc_score
from sklearn.preprocessing import StandardScaler
import keras

from .. import graphiques, modeles
from ..config import GRAINE, HYPERPARAMETRES, PART_VALIDATION
from . import ResultatTache

CODE = "AE_COMPTEURS"


def profils(df_a: pd.DataFrame, nb_mois: int, mois_ref: int):
    """Matrice abonnés x mois, normalisée par la consommation de référence (premiers mois) puis log."""
    df = df_a.copy()
    df["periode"] = pd.to_datetime(df["periode"])
    periodes = sorted(df["periode"].unique())[-nb_mois:]
    p = df[df["periode"].isin(periodes)].pivot_table(index="id_abonne", columns="periode", values="conso_m3").dropna()
    montant = df[df["periode"].isin(periodes[:mois_ref])].groupby("id_abonne")[["montant_dh", "conso_m3"]].sum()
    brut = p.to_numpy(float)
    reference = np.clip(brut[:, :mois_ref].mean(axis=1), 0.5, None)
    relatif = brut / reference[:, None]
    X = np.log(relatif + 0.05).astype("float32")
    prix = (montant["montant_dh"] / montant["conso_m3"].clip(lower=0.1)).reindex(p.index).fillna(7.0).to_numpy(float)
    return p.index.to_numpy(), X, relatif, reference, prix, periodes


def interpreter(relatif: np.ndarray) -> np.ndarray:
    """Forme de l'écart : niveau des 6 derniers mois rapporté à la référence."""
    recent = relatif[:, -6:].mean(axis=1)
    return np.where(recent < 0.15, "COMPTEUR_BLOQUE", np.where(recent < 0.65, "FRAUDE",
                    np.where(recent > 1.4, "FUITE_APRES_COMPTEUR", "ATYPIQUE")))


def regle_annuelle(relatif: np.ndarray) -> np.ndarray:
    """Pratique courante : comparer les 3 derniers mois aux mêmes mois de l'an dernier (écart de plus de 60 %)."""
    r = relatif[:, -3:].mean(axis=1) / np.clip(relatif[:, -15:-12].mean(axis=1), 1e-3, None)
    return (r < 0.4) | (r > 1.6)


def entrainer(df_a: pd.DataFrame, dossier: Path) -> ResultatTache:
    hp = HYPERPARAMETRES[CODE]
    t0 = time.time()
    ids, X, relatif, reference, prix, periodes = profils(df_a, hp["mois"], hp["mois_reference"])
    verite = (df_a.drop_duplicates("id_abonne").set_index("id_abonne")["anomalie_reelle"].reindex(ids))
    y = verite.notna().to_numpy().astype(int)                     # UNIQUEMENT pour l'évaluation

    norm = StandardScaler().fit(X)
    Xn = norm.transform(X)

    def ajuster(masque):
        m = modeles.autoencodeur_profils(X.shape[1], **hp)
        h = m.fit(Xn[masque], Xn[masque], validation_split=PART_VALIDATION, epochs=hp["epoques_max"], batch_size=hp["lot"],
                  callbacks=[modeles.arret_precoce(hp["patience"])], verbose=0, shuffle=True)
        return m, h

    tous = np.ones(len(X), bool)
    m, _ = ajuster(tous)
    s1 = np.mean((m.predict(Xn, verbose=0) - Xn) ** 2, axis=1)
    normal = s1 <= np.percentile(s1, 100 - hp["part_ecartee_pct"])      # apprentissage robuste, sans étiquette
    m, h = ajuster(normal)
    recon = m.predict(Xn, verbose=0)
    score = np.mean((recon - Xn) ** 2, axis=1)
    seuil = float(np.percentile(score[normal], hp["centile_seuil"]))
    suspect = score > seuil

    regle = regle_annuelle(relatif)
    type_probable = interpreter(relatif)
    ecart_m3 = np.abs(reference - relatif[:, -6:].mean(axis=1) * reference)        # m³ / mois
    enjeu = np.round(ecart_m3 * 12 * prix, 2)

    rappel_type = {}
    for t in ["COMPTEUR_BLOQUE", "FUITE_APRES_COMPTEUR", "FRAUDE"]:
        sel = (verite == t).to_numpy()
        rappel_type[t] = {"reseau": round(float(suspect[sel].mean()), 3) if sel.any() else None,
                          "regle": round(float(regle[sel].mean()), 3) if sel.any() else None, "effectif": int(sel.sum())}
    bon_type = float(np.mean(type_probable[suspect & (y == 1)] == verite.to_numpy()[suspect & (y == 1)])) if (suspect & (y == 1)).any() else None

    # Segmentation : k-means sur l'espace latent (forme du profil) + niveau de consommation
    encodeur = keras.Model(m.input, m.get_layer("latent").output)
    z = np.hstack([encodeur.predict(Xn, verbose=0), np.log(reference)[:, None]])
    zs = StandardScaler().fit(z[~suspect]).transform(z)
    km = KMeans(n_clusters=hp["nb_segments"], n_init=10, random_state=GRAINE).fit(zs[~suspect])
    segment = km.predict(zs)
    segments = {}
    for k in range(hp["nb_segments"]):
        sel = (segment == k) & ~suspect
        prof = np.median(relatif[sel], axis=0) if sel.any() else np.ones(relatif.shape[1])
        segments[str(k)] = {"abonnes": int(sel.sum()), "conso_moyenne_m3_mois": round(float(reference[sel].mean()), 1) if sel.any() else None,
                            "amplitude_saisonniere": round(float(prof.max() / max(prof.min(), 1e-3)), 2)}

    # Petits multiples : un exemple normal et un exemple par type d'anomalie détectée
    dec = lambda v: np.exp(norm.inverse_transform(v[None])[0]) - 0.05
    exemples = []
    i_norm = np.where(~suspect & (y == 0))[0]
    if len(i_norm):
        i = i_norm[np.argmin(np.abs(score[i_norm] - np.median(score[i_norm])))]
        exemples.append(("Abonné normal", relatif[i], dec(recon[i]), score[i]))
    for t, lib in [("COMPTEUR_BLOQUE", "Compteur bloqué"), ("FUITE_APRES_COMPTEUR", "Fuite après compteur"), ("FRAUDE", "Fraude")]:
        cand = np.where((verite == t).to_numpy() & suspect)[0]
        if len(cand):
            i = cand[np.argmax(score[cand])]
            exemples.append((lib, relatif[i], dec(recon[i]), score[i]))
    figs = [graphiques.profils_abonnes(exemples, dossier, "compteurs_profils.png"),
            graphiques.distribution_erreurs(score[y == 0], score[y == 1], seuil, dossier, "compteurs_distribution.png")]
    chemin = str(dossier / "modeles" / "autoencodeur_compteurs.keras")
    m.save(chemin)

    sorties = [dict(id_abonne=int(a), score=round(float(s), 6), seuil=round(seuil, 6), segment=int(g),
                    anomalie_probable=str(tp) if sp else None, perte_estimee_dh=float(e) if sp else None)
               for a, s, g, tp, sp, e in zip(ids, score, segment, type_probable, suspect, enjeu)]
    f1_m, f1_r = float(f1_score(y, suspect)), float(f1_score(y, regle))
    # Comparaison à BUDGET ÉGAL : avec autant de contrôles terrain que la règle en déclenche,
    # combien d'anomalies réelles chaque méthode trouve-t-elle ? (pratique des campagnes de contrôle)
    budget = int(regle.sum())
    top = np.argsort(-score)[:budget]
    rappel_budget_ae, rappel_regle = float(y[top].sum() / max(y.sum(), 1)), float(recall_score(y, regle))
    # combien de contrôles faut-il pour trouver 95 % des anomalies en suivant le classement ?
    cumul = np.cumsum(y[np.argsort(-score)]) / max(y.sum(), 1)
    controles_95 = int(np.argmax(cumul >= 0.95) + 1) if cumul[-1] >= 0.95 else None
    auc_m, auc_r = float(roc_auc_score(y, score)), float(roc_auc_score(y, regle.astype(int)))
    metriques = {
        "metrique_principale": "ROC-AUC (classement des contrôles)", "valeur_modele": round(auc_m, 4),
        "reference": "Règle : 3 derniers mois vs l'an dernier (±60 %)", "valeur_reference": round(auc_r, 4),
        "verdict": ("Autoencodeur meilleur : il classe toutes les anomalies, la règle plafonne à "
                    f"{rappel_regle:.0%} même sans limite de contrôles" if auc_m > auc_r else "Règle annuelle au moins aussi bonne"),
        "rappel_budget_egal": round(rappel_budget_ae, 4), "regle_rappel_maximal": round(rappel_regle, 4),
        "budget_regle_controles": budget, "precision_budget_egal": round(float(y[top].mean()), 4) if budget else None,
        "controles_pour_95pct_anomalies": controles_95,
        "f1_seuil_par_defaut": round(f1_m, 4), "regle_f1": round(f1_r, 4),
        "precision": round(float(precision_score(y, suspect, zero_division=0)), 4), "rappel": round(float(recall_score(y, suspect)), 4),
        "roc_auc": round(float(roc_auc_score(y, score)), 4),
        "regle_precision": round(float(precision_score(y, regle, zero_division=0)), 4), "regle_rappel": round(float(recall_score(y, regle)), 4),
        "rappel_par_type": rappel_type, "type_correctement_identifie_pct": round(bon_type * 100, 1) if bon_type is not None else None,
        "abonnes_analyses": int(len(ids)), "anomalies_reelles": int(y.sum()), "suspects": int(suspect.sum()),
        "enjeu_total_suspects_dh_an": round(float(enjeu[suspect].sum()), 0),
        "segments": segments, "seuil_score": round(seuil, 5), "periodes": [str(pd.Timestamp(periodes[0]).date()), str(pd.Timestamp(periodes[-1]).date())],
    }
    r = ResultatTache(CODE, hp, metriques, round(time.time() - t0, 1), len(h.history["loss"]), int(normal.sum()), int(len(ids)),
                      chemin, [], [], figs, h.history)
    r.scores_abonnes = sorties
    return r

"""Architectures des réseaux de neurones (Keras)."""
from __future__ import annotations

from . import config  # noqa: F401  (variables d'environnement TensorFlow)
import keras


def mlp_regression(nb_entrees: int, couches: list[int], dropout: float, taux_apprentissage: float, **_) -> keras.Model:
    """Perceptron multicouche pour la consommation (régression : 1 sortie linéaire)."""
    entree = keras.Input(shape=(nb_entrees,), name="caracteristiques")
    x = entree
    for i, n in enumerate(couches, 1):
        x = keras.layers.Dense(n, activation="relu", name=f"cachee_{i}")(x)
        if i == 1 and dropout:
            x = keras.layers.Dropout(dropout, name="dropout")(x)
    sortie = keras.layers.Dense(1, name="consommation_normalisee")(x)
    modele = keras.Model(entree, sortie, name="MLP_consommation")
    modele.compile(optimizer=keras.optimizers.Adam(taux_apprentissage), loss="mse", metrics=["mae"])
    return modele


def recurrent_apport(type_cellule: str, fenetre_jours: int, nb_variables: int, nb_meteo: int,
                     unites: int, dense: int, taux_apprentissage: float, **_) -> keras.Model:
    """Réseau récurrent (LSTM ou GRU) : 14 jours d'historique + météo prévue du lendemain."""
    hist = keras.Input(shape=(fenetre_jours, nb_variables), name="historique")
    meteo = keras.Input(shape=(nb_meteo,), name="meteo_prevue_j1")
    if type_cellule == "CNN":    # convolution temporelle causale : motifs locaux (épisodes pluvieux, fonte)
        x = keras.layers.Conv1D(unites, 3, padding="causal", activation="relu", name="conv_1")(hist)
        x = keras.layers.Conv1D(unites, 3, padding="causal", dilation_rate=2, activation="relu", name="conv_2")(x)
        x = keras.layers.GlobalAveragePooling1D(name="pooling")(x)
    else:
        cellule = {"LSTM": keras.layers.LSTM, "GRU": keras.layers.GRU}[type_cellule]
        x = cellule(unites, name=type_cellule.lower())(hist)
    x = keras.layers.Concatenate(name="fusion")([x, meteo])
    x = keras.layers.Dense(dense, activation="relu", name="cachee")(x)
    sortie = keras.layers.Dense(1, name="apport_j1")(x)
    modele = keras.Model([hist, meteo], sortie, name=f"{type_cellule}_apport_barrage")
    modele.compile(optimizer=keras.optimizers.Adam(taux_apprentissage), loss="mse", metrics=["mae"])
    return modele


def mlp_comportement_normal(nb_entrees: int, nb_sorties: int, couches: list[int], taux_apprentissage: float, **_) -> keras.Model:
    """Modèle de comportement normal : contexte -> valeurs ATTENDUES des grandeurs surveillées (régression multi-sorties).
    Perte de Huber : robuste aux fuites résiduelles présentes dans les données d'apprentissage."""
    entree = keras.Input(shape=(nb_entrees,), name="contexte")
    x = entree
    for i, n in enumerate(couches, 1):
        x = keras.layers.Dense(n, activation="relu", name=f"cachee_{i}")(x)
    sortie = keras.layers.Dense(nb_sorties, name="debit_nuit_rendement_pression_attendus")(x)
    modele = keras.Model(entree, sortie, name="Comportement_normal_secteur")
    modele.compile(optimizer=keras.optimizers.Adam(taux_apprentissage), loss=keras.losses.Huber())
    return modele


def mlp_classification(nb_entrees: int, couches: list[int], dropout: float, taux_apprentissage: float, **_) -> keras.Model:
    """Classifieur binaire : probabilité de contamination bactérienne."""
    entree = keras.Input(shape=(nb_entrees,), name="mesures_instantanees")
    x = entree
    for i, n in enumerate(couches, 1):
        x = keras.layers.Dense(n, activation="relu", name=f"cachee_{i}")(x)
        if dropout:
            x = keras.layers.Dropout(dropout, name=f"dropout_{i}")(x)
    sortie = keras.layers.Dense(1, activation="sigmoid", name="probabilite_contamination")(x)
    modele = keras.Model(entree, sortie, name="MLP_risque_qualite")
    modele.compile(optimizer=keras.optimizers.Adam(taux_apprentissage), loss="binary_crossentropy",
                   metrics=[keras.metrics.AUC(name="auc")])
    return modele


def arret_precoce(patience: int) -> keras.callbacks.EarlyStopping:
    return keras.callbacks.EarlyStopping(monitor="val_loss", patience=patience, restore_best_weights=True)


# ---------------------------------------------------------------------------------------
# Transformer probabiliste (prévision multi-horizon par quantiles)
# ---------------------------------------------------------------------------------------
QUANTILES = (0.1, 0.5, 0.9)


@keras.saving.register_keras_serializable(package="sigie")
class PositionApprise(keras.layers.Layer):
    """Encodage de position appris : l'attention seule ignore l'ordre des jours."""
    def build(self, forme):
        self.position = self.add_weight(name="position", shape=(forme[1], forme[2]), initializer="random_normal", trainable=True)

    def call(self, x):
        return x + self.position


@keras.saving.register_keras_serializable(package="sigie")
class QuantilesMonotones(keras.layers.Layer):
    """Garantit q10 <= q50 <= q90 par construction : q10 = q50 - softplus(a), q90 = q50 + softplus(b)."""
    def call(self, x):
        med = x[..., 0]
        return keras.ops.stack([med - keras.ops.softplus(x[..., 1]), med, med + keras.ops.softplus(x[..., 2])], axis=-1)


@keras.saving.register_keras_serializable(package="sigie")
def perte_pinball(y_vrai, y_pred):
    """Perte quantile (« pinball ») moyennée sur les quantiles 10, 50 et 90 %."""
    q = keras.ops.convert_to_tensor(QUANTILES, dtype=y_pred.dtype)
    e = keras.ops.expand_dims(y_vrai, -1) - y_pred
    return keras.ops.mean(keras.ops.maximum(q * e, (q - 1.0) * e))


def transformer_quantiles(fenetre: int, nb_variables: int, nb_futur: int, horizon: int, d_modele: int, tetes: int,
                          ff: int, blocs: int, dropout: float, taux_apprentissage: float, **_) -> keras.Model:
    """Encodeur Transformer sur l'historique + calendrier connu des jours à prévoir -> 7 jours x 3 quantiles."""
    hist = keras.Input(shape=(fenetre, nb_variables), name="historique_28_jours")
    futur = keras.Input(shape=(nb_futur,), name="calendrier_7_jours")
    x = keras.layers.Dense(d_modele, name="projection")(hist)
    x = PositionApprise(name="position")(x)
    for i in range(blocs):
        a = keras.layers.MultiHeadAttention(num_heads=tetes, key_dim=d_modele // tetes, dropout=dropout, name=f"attention_{i + 1}")(x, x)
        x = keras.layers.LayerNormalization(epsilon=1e-6, name=f"norme_a_{i + 1}")(x + a)
        f = keras.layers.Dense(ff, activation="relu", name=f"ff1_{i + 1}")(x)
        f = keras.layers.Dropout(dropout)(keras.layers.Dense(d_modele, name=f"ff2_{i + 1}")(f))
        x = keras.layers.LayerNormalization(epsilon=1e-6, name=f"norme_f_{i + 1}")(x + f)
    x = keras.layers.GlobalAveragePooling1D(name="resume")(x)
    x = keras.layers.Concatenate(name="fusion")([x, futur])
    x = keras.layers.Dense(64, activation="relu", name="cachee")(x)
    x = keras.layers.Reshape((horizon, 3))(keras.layers.Dense(horizon * 3, name="sorties_brutes")(x))
    sortie = QuantilesMonotones(name="quantiles_10_50_90")(x)
    modele = keras.Model([hist, futur], sortie, name="Transformer_conso_7j")
    modele.compile(optimizer=keras.optimizers.Adam(taux_apprentissage), loss=perte_pinball)
    return modele


def autoencodeur_profils(nb_entrees: int, couches: list[int], taux_apprentissage: float, **_) -> keras.Model:
    """Autoencodeur dense pour les profils mensuels d'abonnés ; la couche « latent » sert aussi à la segmentation."""
    entree = keras.Input(shape=(nb_entrees,), name="profil_24_mois")
    x = entree
    for i, n in enumerate(couches[:-1], 1):
        x = keras.layers.Dense(n, activation="relu", name=f"encodeur_{i}")(x)
    x = keras.layers.Dense(couches[-1], name="latent")(x)
    for i, n in enumerate(reversed(couches[:-1]), 1):
        x = keras.layers.Dense(n, activation="relu", name=f"decodeur_{i}")(x)
    sortie = keras.layers.Dense(nb_entrees, name="reconstruction")(x)
    modele = keras.Model(entree, sortie, name="Autoencodeur_compteurs")
    modele.compile(optimizer=keras.optimizers.Adam(taux_apprentissage), loss="mse")
    return modele

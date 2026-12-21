"""Architectures Keras des huit modèles de la partie 5 (réseaux volontairement compacts :
quelques centaines à quelques milliers d'exemples, il faut éviter le sur-apprentissage)."""
from __future__ import annotations

import random

import numpy as np

from .config import GRAINE


def fixer_graines(graine: int = GRAINE) -> None:
    import keras
    random.seed(graine)
    np.random.seed(graine)
    keras.utils.set_random_seed(graine)


def arret_precoce(patience: int):
    import keras
    return [keras.callbacks.EarlyStopping(monitor="val_loss", patience=patience, restore_best_weights=True),
            keras.callbacks.ReduceLROnPlateau(monitor="val_loss", factor=0.5, patience=max(patience // 3, 3), min_lr=1e-5)]


def recurrent(cellule: str, fenetre: int, nb_entrees: int, nb_sorties: int, hp: dict):
    """GRU ou LSTM : séquence de `fenetre` jours x `nb_entrees` grandeurs -> `nb_sorties` valeurs futures."""
    import keras
    from keras import layers
    Couche = {"GRU": layers.GRU, "LSTM": layers.LSTM}[cellule]
    entree = keras.Input(shape=(fenetre, nb_entrees))
    x = Couche(hp["unites"], dropout=hp.get("dropout", 0.0))(entree)
    x = layers.Dense(hp["dense"], activation="relu")(x)
    sortie = layers.Dense(nb_sorties)(x)
    modele = keras.Model(entree, sortie, name=f"{cellule}_{fenetre}j")
    modele.compile(optimizer=keras.optimizers.Adam(hp["taux_apprentissage"]), loss="huber", metrics=["mae"])
    return modele


def mlp_regression(nb_entrees: int, nb_sorties: int, couches: list[int], taux: float, dropout: float = 0.0, nom: str = "mlp"):
    import keras
    from keras import layers
    entree = keras.Input(shape=(nb_entrees,))
    x = entree
    for n in couches:
        x = layers.Dense(n, activation="relu")(x)
        if dropout:
            x = layers.Dropout(dropout)(x)
    modele = keras.Model(entree, layers.Dense(nb_sorties)(x), name=nom)
    modele.compile(optimizer=keras.optimizers.Adam(taux), loss="mse", metrics=["mae"])
    return modele


def mlp_classification(nb_entrees: int, nb_classes: int, couches: list[int], taux: float, dropout: float = 0.0, nom: str = "mlp_cls"):
    """nb_classes = 1 : sigmoïde (binaire) ; sinon softmax."""
    import keras
    from keras import layers
    entree = keras.Input(shape=(nb_entrees,))
    x = entree
    for n in couches:
        x = layers.Dense(n, activation="relu")(x)
        if dropout:
            x = layers.Dropout(dropout)(x)
    if nb_classes == 1:
        sortie, perte = layers.Dense(1, activation="sigmoid")(x), "binary_crossentropy"
        metriques = [keras.metrics.AUC(name="auc")]
    else:
        sortie, perte = layers.Dense(nb_classes, activation="softmax")(x), "sparse_categorical_crossentropy"
        metriques = ["accuracy"]
    modele = keras.Model(entree, sortie, name=nom)
    modele.compile(optimizer=keras.optimizers.Adam(taux), loss=perte, metrics=metriques)
    return modele


def autoencodeur(nb_entrees: int, couches: list[int], taux: float, nom: str = "autoencodeur"):
    """Encodeur dense vers un goulot d'étranglement, décodeur symétrique ; l'erreur de reconstruction
    mesure l'écart au fonctionnement normal appris."""
    import keras
    from keras import layers
    entree = keras.Input(shape=(nb_entrees,))
    x = entree
    for n in couches:
        x = layers.Dense(n, activation="relu")(x)
    for n in reversed(couches[:-1]):
        x = layers.Dense(n, activation="relu")(x)
    modele = keras.Model(entree, layers.Dense(nb_entrees)(x), name=nom)
    modele.compile(optimizer=keras.optimizers.Adam(taux), loss="mse")
    return modele

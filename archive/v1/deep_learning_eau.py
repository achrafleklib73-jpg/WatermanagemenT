"""
PROJET  : Système intelligent de gestion des ressources en eau
PARTIE 2: Deep Learning (réseaux de neurones) — TensorFlow / Keras

Modèle 1 — MLP (perceptron multicouche, réseau dense)
    Prévoit la CONSOMMATION QUOTIDIENNE de chaque zone (m³/jour).
    Entrées : température, pluie, jour de la semaine, mois, type de zone,
              consommation de la veille, d'il y a 7 jours, moyenne des 7 derniers jours.

Modèle 2 — LSTM (réseau de neurones récurrent)
    Prévoit l'APPORT D'EAU d'un barrage pour le lendemain (Mm³) :
    pluie + fonte des neiges de la montagne.
    Entrées : les 14 derniers jours (pluie, température, neige, apports)
              + la météo prévue pour le lendemain.

Lien avec la base SQL Server :
    lecture   -> EXEC dbo.sp_ExporterDonneesIA_Consommation / dbo.sp_ExporterDonneesIA_Barrage
    écriture  -> EXEC dbo.sp_EnregistrerPrevision  (table Prevision_IA)
    puis dbo.sp_PlanifierDessalement utilise automatiquement ces prévisions.

Installation :
    TensorFlow n'existe pas encore pour Python 3.14 -> utiliser Python 3.11 (lanceur "py -3.11").
    py -3.11 -m pip install tensorflow pandas scikit-learn matplotlib pyodbc

Utilisation :
    py -3.11 deep_learning_eau.py --source demo                       # sans base : données simulées
    py -3.11 deep_learning_eau.py --source sql --server "localhost\\SQLEXPRESS"
    py -3.11 deep_learning_eau.py --source sql --server monserveur --user sa   # mot de passe : variable SQL_PASSWORD

Sorties (dossier resultats_ia/) :
    modele_consommation_mlp.keras, modele_apport_lstm.keras
    courbes_apprentissage.png, consommation_reel_vs_prevu.png, apport_reel_vs_prevu.png
    previsions.csv
"""

import argparse
import math
import os
from datetime import date, timedelta

os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "2")      # moins de messages TensorFlow

import numpy as np
import pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from sklearn.metrics import mean_absolute_error, r2_score
from sklearn.preprocessing import StandardScaler
from tensorflow import keras

GRAINE = 42          # pour des résultats reproductibles
FENETRE = 14         # nombre de jours d'historique vus par le LSTM
PART_TEST = 0.20     # les 20 % les plus récents servent au test
TYPES_ZONE = ["Urbaine", "Agricole", "Industrielle"]


# =====================================================================================
# 1. DONNÉES
# =====================================================================================
# Mêmes référentiels et mêmes règles que sp_SimulerDonnees (script SQL), pour pouvoir
# tester le Deep Learning sans installer SQL Server.

REGIONS = {
    1: dict(nom="Casablanca-Settat",    altitudes=[60, 370],
            normales=[65, 55, 50, 40, 20, 5, 1, 1, 8, 40, 75, 80]),
    2: dict(nom="Béni Mellal-Khénifra", altitudes=[470, 1350, 830],
            normales=[80, 75, 70, 60, 35, 12, 5, 6, 18, 50, 80, 85]),
    3: dict(nom="Souss-Massa",          altitudes=[20, 250],
            normales=[45, 35, 30, 15, 5, 1, 0, 1, 5, 20, 40, 50]),
}
MONTAGNES = {
    1: dict(nom="Haut Atlas central", region=2, altitude=4071, surface=1500),
    2: dict(nom="Moyen Atlas",        region=2, altitude=3340, surface=2000),
    3: dict(nom="Anti-Atlas",         region=3, altitude=2531, surface=1500),
}
BARRAGES = {
    1: dict(nom="Al Massira",           region=1, montagne=2, capacite=2657, volume=900, bassin=28500, coef=0.020),
    2: dict(nom="Bin El Ouidane",       region=2, montagne=1, capacite=1215, volume=500, bassin=6400,  coef=0.030),
    3: dict(nom="Youssef Ben Tachfine", region=3, montagne=3, capacite=298,  volume=62,  bassin=3800,  coef=0.025),
}
ZONES = {
    1: dict(nom="Casablanca",                    region=1, type="Urbaine",      besoin=645000),
    2: dict(nom="Périmètre irrigué Doukkala",    region=1, type="Agricole",     besoin=900000),
    3: dict(nom="Béni Mellal",                   region=2, type="Urbaine",      besoin=90000),
    4: dict(nom="Périmètre irrigué Tadla",       region=2, type="Agricole",     besoin=1200000),
    5: dict(nom="Grand Agadir",                  region=3, type="Urbaine",      besoin=150000),
    6: dict(nom="Zone industrielle Aït Melloul", region=3, type="Industrielle", besoin=40000),
}
BARRAGE_ZONE = [(1, 1, 60), (1, 2, 100), (2, 3, 100), (2, 4, 100), (3, 5, 40), (3, 6, 100)]


def simuler_donnees(graine=GRAINE):
    """2 ans jusqu'à hier : 1 année normale puis 1 année sèche (pluie x 0,6)."""
    rng = np.random.default_rng(graine)
    hier = date.today() - timedelta(days=1)
    debut = hier - timedelta(days=729)

    volume = {b: float(B["volume"]) for b, B in BARRAGES.items()}
    neige = {m: 0.0 for m in MONTAGNES}
    surface_neige = {m: 0.0 for m in MONTAGNES}
    pluie_region_hist = {r: [] for r in REGIONS}
    lignes_conso, lignes_barrage = [], []

    for i in range(730):
        d = debut + timedelta(days=i)
        facteur_pluie = 1.0 if i < 365 else 0.6
        temp_base = 19 + 8 * math.sin(2 * math.pi * (d.timetuple().tm_yday - 110) / 365)

        # --- pluie et température (moyenne des stations de la région)
        meteo = {}
        for r, R in REGIONS.items():
            pluies, temps = [], []
            for alt in R["altitudes"]:
                pleut = rng.random() < 0.30
                quantite = rng.random()
                p = (R["normales"][d.month - 1] / 9 * (0.2 + 1.6 * quantite)
                     * facteur_pluie * (1 + alt / 2000)) if pleut else 0.0
                t = temp_base - alt * 0.0065 + (rng.random() * 6 - 3)
                pluies.append(round(p, 2))
                temps.append(round(t, 1))
            meteo[r] = (float(np.mean(pluies)), float(np.mean(temps)))
            pluie_region_hist[r].append(meteo[r][0])

        # --- neige en montagne : accumulation / fonte
        fonte, temp_montagne = {}, {}
        for m, M in MONTAGNES.items():
            t = round(temp_base - M["altitude"] * 0.0065 * 0.7, 1)
            p = meteo[M["region"]][0]
            e_hier, s_hier = neige[m], surface_neige[m]
            e = e_hier + (p * 0.5 if t < 2 else 0) - (t * 0.8 if t > 0 else 0)
            e = round(max(0.0, e), 2)
            s = round(M["surface"] * 0.4 * min(1.0, e / 50), 2)
            fonte[m] = (e_hier - e) / 100 * s_hier * 0.2 * 0.3 if (i > 0 and e < e_hier) else 0.0
            neige[m], surface_neige[m], temp_montagne[m] = e, s, t

        # --- consommation quotidienne
        js = d.weekday()                      # 0 = lundi ... 6 = dimanche
        conso = {}
        for z, Z in ZONES.items():
            p, t = meteo[Z["region"]]
            if Z["type"] == "Urbaine":
                f = (0.85 + 0.012 * (t - 18)) * (0.93 if js >= 5 else 1.0)
            elif Z["type"] == "Industrielle":
                f = 0.60 if js >= 5 else 1.0
            else:
                f = (0.60 + 0.04 * (t - 18)) * (0.4 if p > 5 else 1.0)
            f = max(f, 0.15)
            v = round(Z["besoin"] * f * (0.95 + 0.10 * rng.random()), 2)
            conso[z] = v
            lignes_conso.append(dict(
                id_zone=z, nom_zone=Z["nom"], type_zone=Z["type"], besoin_ref_m3_jour=Z["besoin"],
                date_conso=d, jour_semaine=js, mois=d.month,
                temp_moy=round(t, 2), pluie_moy=round(p, 2), volume_m3=v))

        # --- barrages : bilan hydrique
        for b, B in BARRAGES.items():
            pluie_3j = sum(pluie_region_hist[B["region"]][-3:])
            apport = (pluie_3j / 3 * B["bassin"] * B["coef"] / 1000
                      + fonte[B["montagne"]] + B["bassin"] * 0.000005)
            t_reg = meteo[B["region"]][1]
            evap = volume[b] * 0.0003 * (t_reg / 20 if t_reg > 0 else 0)
            lacher = sum(conso[z] * part / 100 for (bb, z, part) in BARRAGE_ZONE if bb == b) / 1e6
            v = volume[b] + apport - lacher - evap
            v = min(v, B["capacite"])
            if v < 0:
                lacher, v = max(0.0, lacher + v), 0.0
            volume[b] = v
            lignes_barrage.append(dict(
                id_barrage=b, nom_barrage=B["nom"], date_mesure=d,
                pluie_mm=round(meteo[B["region"]][0], 2), temperature_c=round(t_reg, 2),
                neige_cm=neige[B["montagne"]], temp_montagne_c=temp_montagne[B["montagne"]],
                apport_mm3=round(apport, 4), lacher_mm3=round(lacher, 4),
                evaporation_mm3=round(evap, 4), volume_mm3=round(v, 4),
                taux_pct=round(v * 100 / B["capacite"], 2)))

    df_c = pd.DataFrame(lignes_conso).sort_values(["id_zone", "date_conso"])
    serie = df_c.groupby("id_zone")["volume_m3"]
    # mêmes colonnes que LAG(...) / AVG(...) OVER (...) dans sp_ExporterDonneesIA_Consommation
    df_c["conso_j1"] = serie.shift(1)
    df_c["conso_j7"] = serie.shift(7)
    df_c["conso_moy7"] = serie.transform(lambda s: s.shift(1).rolling(7, min_periods=1).mean())
    df_b = pd.DataFrame(lignes_barrage)
    return preparer_types(df_c, "date_conso"), preparer_types(df_b, "date_mesure")


def lire_procedure(conn, requete):
    cur = conn.cursor()
    cur.execute(requete)
    colonnes = [c[0] for c in cur.description]
    return pd.DataFrame.from_records(cur.fetchall(), columns=colonnes)


def preparer_types(df, colonne_date):
    """Decimal (pyodbc) -> float, date -> datetime."""
    for c in df.columns:
        if c != colonne_date and df[c].dtype == object:
            try:
                df[c] = pd.to_numeric(df[c])
            except (ValueError, TypeError):
                pass
    df[colonne_date] = pd.to_datetime(df[colonne_date])
    return df.reset_index(drop=True)


def connexion_sql(args):
    import pyodbc
    chaine = (f"DRIVER={{{args.driver}}};SERVER={args.server};DATABASE={args.database};"
              "TrustServerCertificate=yes;")
    if args.user:
        chaine += f"UID={args.user};PWD={os.environ.get('SQL_PASSWORD', '')};"
    else:
        chaine += "Trusted_Connection=yes;"
    return pyodbc.connect(chaine)


def lire_donnees_sql(conn):
    df_c = lire_procedure(conn, "EXEC dbo.sp_ExporterDonneesIA_Consommation")
    df_b = lire_procedure(conn, "EXEC dbo.sp_ExporterDonneesIA_Barrage")
    return preparer_types(df_c, "date_conso"), preparer_types(df_b, "date_mesure")


def date_de_coupure(dates):
    """Découpage chronologique : on apprend sur le passé, on teste sur la période la plus récente."""
    uniques = np.sort(pd.Series(dates).unique())
    return uniques[int(len(uniques) * (1 - PART_TEST))]


# =====================================================================================
# 2. MODÈLE 1 — MLP : consommation quotidienne
# =====================================================================================
def caracteristiques_conso(df):
    ref = df["besoin_ref_m3_jour"].astype(float)          # normalisation par zone
    js = df["jour_semaine"].astype(float)
    mois = df["mois"].astype(float)
    X = pd.DataFrame({
        "temperature": df["temp_moy"].astype(float),
        "pluie":       df["pluie_moy"].astype(float),
        "jour_sin":    np.sin(2 * np.pi * js / 7),
        "jour_cos":    np.cos(2 * np.pi * js / 7),
        "week_end":    (js >= 5).astype(float),
        "mois_sin":    np.sin(2 * np.pi * mois / 12),
        "mois_cos":    np.cos(2 * np.pi * mois / 12),
        "conso_j1":    df["conso_j1"].astype(float) / ref,
        "conso_j7":    df["conso_j7"].astype(float) / ref,
        "conso_moy7":  df["conso_moy7"].astype(float) / ref,
    }, index=df.index)
    for t in TYPES_ZONE:
        X["type_" + t] = (df["type_zone"] == t).astype(float)
    return X


def creer_mlp(nb_entrees):
    modele = keras.Sequential([
        keras.layers.Input(shape=(nb_entrees,)),
        keras.layers.Dense(64, activation="relu", name="cachee_1"),
        keras.layers.Dropout(0.1),
        keras.layers.Dense(32, activation="relu", name="cachee_2"),
        keras.layers.Dense(1, name="consommation"),        # régression : 1 sortie, pas d'activation
    ], name="MLP_consommation")
    modele.compile(optimizer=keras.optimizers.Adam(1e-3), loss="mse", metrics=["mae"])
    return modele


def entrainer_modele_consommation(df_c, dossier):
    df = (df_c.dropna(subset=["conso_j1", "conso_j7", "conso_moy7", "temp_moy"])
              .sort_values(["date_conso", "id_zone"]).reset_index(drop=True))
    X = caracteristiques_conso(df).values.astype("float32")
    y = (df["volume_m3"] / df["besoin_ref_m3_jour"]).values.astype("float32")

    coupure = date_de_coupure(df["date_conso"])
    app, test = (df["date_conso"] < coupure).values, (df["date_conso"] >= coupure).values

    normaliseur = StandardScaler().fit(X[app])
    modele = creer_mlp(X.shape[1])
    arret = keras.callbacks.EarlyStopping(monitor="val_loss", patience=20, restore_best_weights=True)
    historique = modele.fit(normaliseur.transform(X[app]), y[app], validation_split=0.15,
                            epochs=300, batch_size=32, callbacks=[arret], verbose=0)

    ref_test = df.loc[test, "besoin_ref_m3_jour"].values
    prevu = modele.predict(normaliseur.transform(X[test]), verbose=0).ravel() * ref_test
    reel = df.loc[test, "volume_m3"].values
    naif = df.loc[test, "conso_j1"].values                 # méthode naïve : "demain = aujourd'hui"

    resultats = df.loc[test, ["id_zone", "nom_zone", "date_conso", "volume_m3"]].copy()
    resultats["prevu_m3"] = prevu
    resultats["naif_m3"] = naif

    mape = np.mean(np.abs(prevu - reel) / reel) * 100
    mape_naif = np.mean(np.abs(naif - reel) / reel) * 100
    print("\n=== MODÈLE 1 : MLP — consommation quotidienne ===")
    print(f"Apprentissage : {app.sum()} lignes | Test : {test.sum()} lignes (à partir du {pd.Timestamp(coupure):%d/%m/%Y})")
    print(f"Époques effectuées : {len(historique.history['loss'])}")
    print(f"Erreur moyenne (MAPE) réseau de neurones : {mape:.2f} %   | méthode naïve : {mape_naif:.2f} %")
    print(f"R² : {r2_score(reel, prevu):.3f}")
    par_zone = (resultats.assign(err=np.abs(resultats.prevu_m3 - resultats.volume_m3) / resultats.volume_m3 * 100,
                                 err_naif=np.abs(resultats.naif_m3 - resultats.volume_m3) / resultats.volume_m3 * 100)
                .groupby("nom_zone")[["err", "err_naif"]].mean().round(2)
                .rename(columns={"err": "MAPE_reseau_%", "err_naif": "MAPE_naif_%"}))
    print(par_zone.to_string())

    # graphique : la zone urbaine la plus grande
    zone = df.loc[df.type_zone == "Urbaine"].sort_values("besoin_ref_m3_jour").iloc[-1]["id_zone"]
    r = resultats[resultats.id_zone == zone]
    plt.figure(figsize=(11, 4))
    plt.plot(r.date_conso, r.volume_m3, label="Réel", linewidth=1.5)
    plt.plot(r.date_conso, r.prevu_m3, label="Réseau de neurones (MLP)", linewidth=1.2)
    plt.title(f"Consommation quotidienne — {r.nom_zone.iloc[0]} (période de test)")
    plt.ylabel("m³ / jour")
    plt.legend()
    plt.tight_layout()
    plt.savefig(os.path.join(dossier, "consommation_reel_vs_prevu.png"), dpi=120)
    plt.close()

    modele.save(os.path.join(dossier, "modele_consommation_mlp.keras"))
    return modele, normaliseur, historique, dict(mape=mape, mape_naif=mape_naif)


def prevoir_consommation(modele, normaliseur, df_c):
    """Prévision du premier jour sans donnée, pour chaque zone."""
    date_cible = df_c["date_conso"].max() + timedelta(days=1)
    lignes = []
    for z, g in df_c.sort_values("date_conso").groupby("id_zone"):
        serie = g.set_index("date_conso")["volume_m3"]
        derniere = g.iloc[-1]
        j1 = serie.get(date_cible - timedelta(days=1), serie.iloc[-1])
        j7 = serie.get(date_cible - timedelta(days=7), serie.iloc[-7])
        moy7 = serie[(serie.index >= date_cible - timedelta(days=7)) & (serie.index < date_cible)]
        lignes.append(dict(
            id_zone=z, nom_zone=derniere["nom_zone"], type_zone=derniere["type_zone"],
            besoin_ref_m3_jour=derniere["besoin_ref_m3_jour"],
            # météo du jour cible inconnue ici : on reprend la dernière observée
            # (à remplacer par le bulletin météo du lendemain)
            temp_moy=derniere["temp_moy"], pluie_moy=derniere["pluie_moy"],
            jour_semaine=date_cible.weekday(), mois=date_cible.month,
            conso_j1=j1, conso_j7=j7, conso_moy7=moy7.mean() if len(moy7) else serie.iloc[-7:].mean()))
    futur = pd.DataFrame(lignes)
    X = normaliseur.transform(caracteristiques_conso(futur).values.astype("float32"))
    futur["valeur"] = modele.predict(X, verbose=0).ravel() * futur["besoin_ref_m3_jour"].values
    return pd.DataFrame({
        "type_prevision": "CONSOMMATION", "id_objet": futur["id_zone"], "nom": futur["nom_zone"],
        "date_cible": date_cible.date(), "valeur": futur["valeur"].round(2), "unite": "m3",
        "modele": "MLP_v1"})


# =====================================================================================
# 3. MODÈLE 2 — LSTM : apport d'eau des barrages (pluie + neige)
# =====================================================================================
def construire_sequences(df_b, apport_ref):
    X_seq, X_meteo, y, infos = [], [], [], []
    for b, g in df_b.sort_values("date_mesure").groupby("id_barrage"):
        g = g.reset_index(drop=True)
        ref = apport_ref[b]
        temp_m = g["temp_montagne_c"].fillna(g["temperature_c"]).astype(float).values
        pluie = g["pluie_mm"].astype(float).values
        temp = g["temperature_c"].astype(float).values
        apport = g["apport_mm3"].astype(float).values
        jour = np.column_stack([pluie / 10, temp / 10, g["neige_cm"].astype(float).values / 100,
                                temp_m / 10, apport / ref]).astype("float32")
        for t in range(FENETRE - 1, len(g) - 1):
            X_seq.append(jour[t - FENETRE + 1: t + 1])                       # 14 derniers jours
            X_meteo.append([pluie[t + 1] / 10, temp[t + 1] / 10, temp_m[t + 1] / 10])  # météo prévue demain
            y.append(apport[t + 1] / ref)
            infos.append((b, g.loc[t + 1, "nom_barrage"], g.loc[t + 1, "date_mesure"], apport[t], apport[t + 1]))
    infos = pd.DataFrame(infos, columns=["id_barrage", "nom_barrage", "date_cible", "apport_veille", "apport_reel"])
    return (np.array(X_seq, dtype="float32"), np.array(X_meteo, dtype="float32"),
            np.array(y, dtype="float32"), infos)


def creer_lstm(nb_variables):
    entree_hist = keras.Input(shape=(FENETRE, nb_variables), name="historique_14_jours")
    entree_meteo = keras.Input(shape=(3,), name="meteo_prevue_demain")
    x = keras.layers.LSTM(32, name="lstm")(entree_hist)
    x = keras.layers.Concatenate(name="fusion")([x, entree_meteo])
    x = keras.layers.Dense(16, activation="relu", name="cachee")(x)
    sortie = keras.layers.Dense(1, name="apport_demain")(x)
    modele = keras.Model([entree_hist, entree_meteo], sortie, name="LSTM_apport_barrage")
    modele.compile(optimizer=keras.optimizers.Adam(1e-3), loss="mse", metrics=["mae"])
    return modele


def entrainer_modele_apport(df_b, dossier):
    coupure = date_de_coupure(df_b["date_mesure"])
    apport_ref = (df_b[df_b["date_mesure"] < coupure].groupby("id_barrage")["apport_mm3"].mean()
                  .clip(lower=1e-3).to_dict())
    X_seq, X_meteo, y, infos = construire_sequences(df_b, apport_ref)

    app = (infos["date_cible"] < coupure).values
    test = ~app
    ordre = np.argsort(infos.loc[app, "date_cible"].values, kind="stable")   # validation = dates les plus récentes

    modele = creer_lstm(X_seq.shape[2])
    arret = keras.callbacks.EarlyStopping(monitor="val_loss", patience=15, restore_best_weights=True)
    historique = modele.fit([X_seq[app][ordre], X_meteo[app][ordre]], y[app][ordre], validation_split=0.15,
                            epochs=150, batch_size=32, callbacks=[arret], verbose=0)

    refs = infos.loc[test, "id_barrage"].map(apport_ref).values
    prevu = modele.predict([X_seq[test], X_meteo[test]], verbose=0).ravel() * refs
    res = infos.loc[test].copy()
    res["apport_prevu"] = np.clip(prevu, 0, None)

    print("\n=== MODÈLE 2 : LSTM — apport d'eau des barrages (Mm³ / jour) ===")
    print(f"Séquences d'apprentissage : {app.sum()} | test : {test.sum()} | époques : {len(historique.history['loss'])}")
    lignes = []
    for nom, g in res.groupby("nom_barrage"):
        lignes.append(dict(barrage=nom,
                           MAE_reseau=mean_absolute_error(g.apport_reel, g.apport_prevu),
                           MAE_naif=mean_absolute_error(g.apport_reel, g.apport_veille),
                           R2_reseau=r2_score(g.apport_reel, g.apport_prevu)))
    tableau = pd.DataFrame(lignes).set_index("barrage").round(4)
    print(tableau.to_string())
    print("(MAE_naif = on suppose que l'apport de demain = celui d'aujourd'hui)")

    noms = list(res.nom_barrage.unique())
    fig, axes = plt.subplots(len(noms), 1, figsize=(11, 3 * len(noms)), sharex=True)
    for ax, nom in zip(np.atleast_1d(axes), noms):
        g = res[res.nom_barrage == nom]
        ax.plot(g.date_cible, g.apport_reel, label="Réel", linewidth=1.5)
        ax.plot(g.date_cible, g.apport_prevu, label="Réseau LSTM", linewidth=1.2)
        ax.set_title(f"Apport quotidien — barrage {nom}")
        ax.set_ylabel("Mm³ / jour")
        ax.legend(loc="upper right")
    plt.tight_layout()
    plt.savefig(os.path.join(dossier, "apport_reel_vs_prevu.png"), dpi=120)
    plt.close()

    modele.save(os.path.join(dossier, "modele_apport_lstm.keras"))
    return modele, apport_ref, historique, tableau


def prevoir_apport(modele, df_b, apport_ref):
    lignes = []
    for b, g in df_b.sort_values("date_mesure").groupby("id_barrage"):
        g = g.reset_index(drop=True)
        ref = apport_ref[b]
        temp_m = g["temp_montagne_c"].fillna(g["temperature_c"]).astype(float).values
        hist = np.column_stack([g["pluie_mm"].astype(float).values / 10,
                                g["temperature_c"].astype(float).values / 10,
                                g["neige_cm"].astype(float).values / 100,
                                temp_m / 10,
                                g["apport_mm3"].astype(float).values / ref])[-FENETRE:].astype("float32")
        # météo prévue : à remplacer par le bulletin météo (ici : dernière valeur observée)
        meteo = np.array([[g["pluie_mm"].iloc[-1] / 10, g["temperature_c"].iloc[-1] / 10, temp_m[-1] / 10]],
                         dtype="float32")
        apport = max(0.0, float(modele.predict([hist[None, ...], meteo], verbose=0)[0, 0]) * ref)
        sorties_7j = (g["lacher_mm3"].iloc[-7:] + g["evaporation_mm3"].iloc[-7:]).mean()
        lignes.append(dict(type_prevision="APPORT_BARRAGE", id_objet=b, nom=g["nom_barrage"].iloc[-1],
                           date_cible=(g["date_mesure"].iloc[-1] + timedelta(days=1)).date(),
                           valeur=round(apport, 4), unite="Mm3", modele="LSTM_v1",
                           volume_prevu_mm3=round(float(g["volume_mm3"].iloc[-1]) + apport - sorties_7j, 2)))
    return pd.DataFrame(lignes)


# =====================================================================================
# 4. PROGRAMME PRINCIPAL
# =====================================================================================
def courbes_apprentissage(h1, h2, dossier):
    fig, axes = plt.subplots(1, 2, figsize=(11, 4))
    for ax, h, titre in [(axes[0], h1, "MLP consommation"), (axes[1], h2, "LSTM apport barrage")]:
        ax.plot(h.history["loss"], label="apprentissage")
        ax.plot(h.history["val_loss"], label="validation")
        ax.set_title(f"Courbe d'apprentissage — {titre}")
        ax.set_xlabel("époque")
        ax.set_ylabel("erreur (MSE)")
        ax.set_yscale("log")
        ax.legend()
    plt.tight_layout()
    plt.savefig(os.path.join(dossier, "courbes_apprentissage.png"), dpi=120)
    plt.close()


def main():
    p = argparse.ArgumentParser(description="Deep Learning pour la gestion de l'eau")
    p.add_argument("--source", choices=["demo", "sql"], default="demo")
    p.add_argument("--server", default="localhost")
    p.add_argument("--database", default="GestionEau")
    p.add_argument("--driver", default="ODBC Driver 17 for SQL Server")
    p.add_argument("--user", default=None, help="sinon : authentification Windows")
    p.add_argument("--sortie", default="resultats_ia")
    args = p.parse_args()

    keras.utils.set_random_seed(GRAINE)
    os.makedirs(args.sortie, exist_ok=True)

    conn = None
    if args.source == "sql":
        conn = connexion_sql(args)
        df_c, df_b = lire_donnees_sql(conn)
        print("Données lues depuis SQL Server.")
    else:
        df_c, df_b = simuler_donnees()
        print("Données simulées (mode démo).")
    print(f"{len(df_c)} lignes de consommation | {len(df_b)} mesures de barrages | "
          f"du {df_c.date_conso.min():%d/%m/%Y} au {df_c.date_conso.max():%d/%m/%Y}")

    mlp, normaliseur, h1, _ = entrainer_modele_consommation(df_c, args.sortie)
    lstm, apport_ref, h2, _ = entrainer_modele_apport(df_b, args.sortie)
    courbes_apprentissage(h1, h2, args.sortie)

    prev_conso = prevoir_consommation(mlp, normaliseur, df_c)
    prev_apport = prevoir_apport(lstm, df_b, apport_ref)
    previsions = pd.concat([prev_conso, prev_apport], ignore_index=True)
    previsions.to_csv(os.path.join(args.sortie, "previsions.csv"), index=False, encoding="utf-8-sig")

    print("\n=== PRÉVISIONS ===")
    print(previsions.drop(columns=["type_prevision"]).fillna("").to_string(index=False))

    if conn is not None:
        cur = conn.cursor()
        for r in previsions.itertuples():
            cur.execute("EXEC dbo.sp_EnregistrerPrevision ?, ?, ?, ?, ?",
                        r.type_prevision, int(r.id_objet), r.date_cible, float(r.valeur), r.modele)
        conn.commit()
        conn.close()
        date_c = prev_conso["date_cible"].iloc[0]
        print("\nPrévisions enregistrées dans dbo.Prevision_IA. Pour les utiliser dans SQL Server :")
        print(f"  DECLARE @v DECIMAL(14,2), @c DECIMAL(16,2);\n"
              f"  EXEC dbo.sp_PlanifierDessalement @id_region = 3, @date_cible = '{date_c:%Y-%m-%d}',\n"
              f"       @volume_recommande_m3 = @v OUTPUT, @cout_estime_dh = @c OUTPUT;")
    print(f"\nFichiers créés dans le dossier : {os.path.abspath(args.sortie)}")


if __name__ == "__main__":
    main()

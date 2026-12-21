# Inventaire des objets programmables — SIGIE

_Généré automatiquement depuis la base le 20/12/2026 à 18:27 par `outils/generer_docs.py` — ne pas modifier à la main._

| Type | Nombre |
|---|---|
| Fonctions table (inline) | 6 |
| Fonctions scalaires | 17 |
| Procédures stockées | 101 |
| Fonctions table (multi-instructions) | 1 |
| Triggers | 9 |
| Vues | 20 |

## Fonctions scalaires (17)

| Objet | Rôle |
|---|---|
| `distrib.fn_ConsommationMoyenne` |  |
| `distrib.fn_ILI` |  |
| `distrib.fn_MontantFacture` | Facture TTC (DH) avec tarification PROGRESSIVE par tranches + redevance fixe + TVA |
| `distrib.fn_RendementReseau` | Rendement du réseau d'un secteur (%) = volume facturé / volume injecté |
| `hydro.fn_ApportFonteNeige` | Apport de la fonte des neiges (Mm³) : fonte (m) x surface enneigée (km²) x 0,2 (équivalent eau) x 0,3 (part qui ruisselle) |
| `hydro.fn_ClasseSPI` | Catégories de McKee et al. (1993), reprises par le guide SPI de l'OMM (n° 1090) |
| `hydro.fn_ET0_Hargreaves` |  |
| `hydro.fn_EtatBarrage` | État : CRITIQUE / ALERTE / NORMAL / PLEIN |
| `hydro.fn_IndiceSecheresse` | Indice de sécheresse : pluie des 30 derniers jours en % de la normale du mois (NULL en saison sèche) |
| `hydro.fn_JoursAutonomie` | Jours d'autonomie s'il ne pleut plus : volume utile / (lâchers + évaporation moyens des 30 derniers jours) |
| `hydro.fn_PluieCumulee` | Pluie cumulée d'une région (moyenne des stations, mm) |
| `hydro.fn_RayonnementExtraterrestre` |  |
| `hydro.fn_SPI` |  |
| `hydro.fn_TauxRemplissage` |  |
| `hydro.fn_TendanceNappe` | Tendance d'une nappe (m/an) par RÉGRESSION LINÉAIRE (moindres carrés) sur la profondeur |
| `qualite.fn_NonConformites` | Liste des paramètres hors norme (NULL si l'analyse est conforme) |
| `ref.fn_Param` | Lecture d'un paramètre métier (les seuils sont modifiables sans redéployer le code) |

## Fonctions table (inline) (6)

| Objet | Rôle |
|---|---|
| `distrib.fn_BesoinsIrrigation` | Besoins d'irrigation théoriques d'une période, comparés aux volumes réellement distribués |
| `distrib.fn_MontantFactureTable` | Même calcul en fonction TABLE INLINE : l'optimiseur l'intègre au plan de la requête appelante |
| `distrib.fn_OuvragesImpactes` | CTE RÉCURSIVE : tous les ouvrages situés en aval d'un ouvrage (impact d'une panne) |
| `pilotage.fn_BilanQuotidien` | Bilan hydrique d'une journée par région : demande vs barrages / eau de mer / nappes |
| `secu.fn_PredicatRegion` |  |
| `secu.fn_PredicatSecteur` |  |

## Fonctions table (multi-instructions) (1)

| Objet | Rôle |
|---|---|
| `hydro.fn_ProjectionBarrage` | Fonction TABLE MULTI-INSTRUCTIONS : projection jour par jour d'un barrage |

## Vues (20)

| Objet | Rôle |
|---|---|
| `assain.vw_ReutilisationEauxUsees` |  |
| `distrib.vw_BilanEauIWA` |  |
| `distrib.vw_ConsoMensuelle` | VUE INDEXÉE : consommation mensuelle pré-agrégée (maintenue automatiquement par SQL Server) |
| `distrib.vw_ConsommationJournaliere` |  |
| `distrib.vw_FacturationMensuelle` |  |
| `distrib.vw_PerformanceSecteurs` | Performance des secteurs sur les 30 derniers jours : rendement, eau non facturée, débit de nuit |
| `hydro.vw_Envasement` |  |
| `hydro.vw_EtatBarrages` |  |
| `hydro.vw_EtatNappes` |  |
| `hydro.vw_IndiceSPI` |  |
| `hydro.vw_PositionCourbeGestion` |  |
| `ia.vw_DeriveModeles` | Seuil ADAPTATIF : l'erreur glissante des 14 derniers jours est comparée à la DISTRIBUTION des erreurs |
| `ia.vw_PerformanceModeles` |  |
| `ia.vw_PrevisionsVsReel` | Prévisions de consommation comparées au réel (quand le réel est connu) |
| `ia.vw_SuspectsCompteurs` | d'abord les anomalies dont la forme est identifiée (plus sûres), puis l'enjeu financier |
| `pilotage.vw_AlertesActives` |  |
| `pilotage.vw_EnergieCarbone` |  |
| `pilotage.vw_InterventionsOuvertes` |  |
| `pilotage.vw_TableauBordNational` | Indicateurs nationaux en une ligne (alimente le bandeau du tableau de bord) |
| `qualite.vw_ConformiteQualite` |  |

## Triggers (9)

| Objet | Rôle |
|---|---|
| `assain.trg_TraitementSTEP_Saturation` | T7. Station d'épuration proche de la saturation (rejets d'eaux non traitées) |
| `distrib.trg_Consommation_Surconsommation` | T4. Consommation au-dessus du quota (fuite, gaspillage, non-respect du rationnement) |
| `hydro.trg_MesureBarrage_Alerte` | T1. Barrage : niveau bas / critique + déversement (barrage plein, crue) |
| `hydro.trg_MesureBarrage_ProtegerHistorique` | T2. INSTEAD OF DELETE : l'historique des barrages est une donnée réglementaire, on ne le supprime pas |
| `hydro.trg_MesureNappe_Suivi` | T5. Nappe : met à jour le niveau courant et alerte si la profondeur critique est atteinte |
| `hydro.trg_Pluviometrie_Crue` | T3. Pluie : fortes pluies => risque de crue |
| `pilotage.trg_Alerte_Notification` |  |
| `pilotage.trg_Intervention_Cycle` | T8. Cycle de vie d'une intervention : pas de réouverture ; la clôture traite l'alerte liée |
| `qualite.trg_Analyse_Conformite` | T6. Qualité : calcule la conformité, alerte, et ouvre une intervention en cas de contamination |

## Procédures stockées (101)

| Objet | Rôle |
|---|---|
| `audit.sp_ControleQualiteDonnees` | Contrôle des données : jours manquants ("gaps and islands") + valeurs aberrantes (z-score) |
| `audit.sp_DictionnaireDonnees` | Dictionnaire de données généré depuis le catalogue système (sert aussi à produire la documentation) |
| `audit.sp_LogErreur` | À appeler dans un bloc CATCH : enregistre l'erreur courante |
| `audit.sp_RapportPerformance` | 1) les tables les plus volumineuses |
| `audit.sp_Sauvegarder` | Sauvegarde complète « copy-only » avec somme de contrôle, puis vérification du fichier |
| `audit.sp_VerifierIntegrite` |  |
| `distrib.sp_AnalyseImpactPanne` | Impact d'une panne d'ouvrage (CTE récursive) : qui est privé d'eau ? |
| `distrib.sp_CheminsDepuis` | Tous les ouvrages atteignables depuis un ouvrage, avec le plus court chemin (SHORTEST_PATH). |
| `distrib.sp_EnregistrerConsommation` |  |
| `distrib.sp_GenererFactures` | Facturation mensuelle de tous les abonnés (MERGE ensembliste + OUTPUT $action) |
| `distrib.sp_ModifierTarif` | Changement de tarif tracé : la table temporelle conserve l'ancien prix automatiquement |
| `distrib.sp_ProvenanceSecteurs` | D'où vient l'eau de chaque secteur ? (toutes les sources qui l'atteignent) |
| `distrib.sp_SynchroniserGraphe` |  |
| `hydro.sp_AjouterMesureBarrage` | Mesure quotidienne d'un barrage : volume(J) = volume(J-1) + apports - lâchers - évaporation |
| `hydro.sp_AjouterMesurePluie` | Saisie d'un relevé de pluie : MERGE (insertion ou correction) |
| `ia.sp_EnregistrerEntrainement` |  |
| `ia.sp_EnregistrerPrevisions` | Import en lot : [{"type_prevision":"CONSOMMATION","id_objet":1,"date_cible":"2026-11-22","valeur":..}, ...] |
| `ia.sp_EnregistrerScoresAbonnes` |  |
| `ia.sp_EnregistrerScoresAnomalie` |  |
| `ia.sp_Export_Abonnes` | Export : 24 derniers mois de factures. Les colonnes « anomalie_* » servent UNIQUEMENT à l'évaluation. |
| `ia.sp_Export_Barrage` | Modèle 2 (LSTM / GRU) : apports des barrages (pluie + neige) |
| `ia.sp_Export_Consommation` | Modèle 1 (MLP) : consommation quotidienne par zone |
| `ia.sp_Export_Qualite` | Modèle 4 (classifieur) : analyses + pluie des 3 derniers jours. Cible = contamination (coliformes > 0) |
| `ia.sp_Export_Secteurs` | Modèle 3 (comportement normal) : mesures des secteurs + contexte (météo, calendrier). |
| `ia.sp_RejouerDetection` | Rejeu de la détection de fuites jour par jour (validation opérationnelle) : |
| `ia.sp_SurveillerDerive` |  |
| `ia.sp_TraiterAnomalies` | Fuites : >= 2 jours anormaux sur les @nb_jours derniers jours -> alerte + intervention priorisée |
| `ia.sp_TraiterRisqueQualite` | Qualité : l'IA prédit un risque de contamination AVANT le résultat du laboratoire |
| `ia.sp_TraiterSuspectsCompteurs` | Ouvre les contrôles de compteur les plus rentables (perte estimée décroissante), dans la limite journalière |
| `pilotage.sp_AllouerEau` | Allocation exceptionnelle d'eau. Règle de priorité : l'eau potable peut descendre jusqu'au |
| `pilotage.sp_CalculerKPI` | Indicateurs clés du jour (national + par région), écrits par MERGE dans KPI_Journalier |
| `pilotage.sp_CalculerKPI_Avances` |  |
| `pilotage.sp_ChangerStatutIntervention` |  |
| `pilotage.sp_EnvoyerNotifications` | Envoi par lots (simulé) : en production, un service externe appellerait cette procédure |
| `pilotage.sp_GenererAlertes` | Détection automatique : sécheresse (CURSEUR régions), autonomie (CURSEUR barrages), |
| `pilotage.sp_MonteCarloSecheresse` |  |
| `pilotage.sp_OptimiserMix` | @afficher : 0 = rien, 1 = détail + synthèse, 2 = détail seul (utilisable par INSERT ... EXEC) |
| `pilotage.sp_OptimiserTransferts` | Optimisation gloutonne : chaque barrage sous sa courbe reçoit de l'eau des donneurs au-dessus de |
| `pilotage.sp_OuvrirIntervention` | Interventions terrain |
| `pilotage.sp_PlanHebdomadaireDessalement` |  |
| `pilotage.sp_PlanifierDessalement` | L'EAU DE MER : volume à dessaler pour une date (paramètres OUTPUT) |
| `pilotage.sp_PlanifierTournees` |  |
| `pilotage.sp_PlanRationnement` | Rationnement automatique selon l'état des barrages (TRANSACTION + OUTPUT ; historisé par la table temporelle) |
| `pilotage.sp_RapportMensuel` | Rapport mensuel complet (plusieurs jeux de résultats : fenêtres, RANK, PIVOT) |
| `pilotage.sp_RecommanderLachersPreventifs` |  |
| `pilotage.sp_SimulerDonnees` | @facteur_pluie : 1 = année normale, 0.6 = année sèche ; @delta_temp : réchauffement (°C) |
| `pilotage.sp_SimulerScenario` | */ |
| `pilotage.sp_TableauBord_JSON` | Données du tableau de bord au format JSON (consommées par l'application web) |
| `pilotage.sp_TraitementQuotidien` | on n'annule que si la transaction est condamnée : une transaction de l'appelant reste intacte |
| `qualite.sp_EnregistrerAnalyse` |  |
| `qualite.sp_SaisirResultatLabo` | Résultat du laboratoire (48 h après le prélèvement) : le trigger réévalue la conformité |
| `test.sp_AssertEgal` |  |
| `test.sp_AssertVrai` |  |
| `test.sp_ExecuterTous` |  |
| `test.t_Allocation_EauPotableAcceptee` |  |
| `test.t_Allocation_RefuseeSousLePlancher` |  |
| `test.t_Barrage_BilanHydrique` |  |
| `test.t_Barrage_DateAnterieureRefusee` |  |
| `test.t_Barrage_DeversementEtAlerte` |  |
| `test.t_Carbone_DessalementRenouvelable` |  |
| `test.t_Compteurs_ImportEtControlesPriorises` |  |
| `test.t_Crue_LacherPreventifSiBarragePlein` |  |
| `test.t_Derive_AlerteSiErreurExplose` | prévisions fausses de 50 % sur les 10 derniers jours -> erreur récente 25 fois l'erreur de test |
| `test.t_Dessalement_RespecteLaCapacite` |  |
| `test.t_Envasement_Projection` | 0,5 %/an pendant 20 ans : capacité x 0,995^20 ≈ 0,9046 |
| `test.t_ET0_OrdreDeGrandeurEte` |  |
| `test.t_Facture_TarificationProgressive` | 15 m³ : 6 x 2,80 + 6 x 7,50 + 3 x 9,80 = 91,20 HT ; + 7 DH de redevance ; x 1,07 (TVA) = 105,07 |
| `test.t_Facture_VersionInlineIdentiqueAuScalaire` | l'optimisation (fonction table inline) doit donner exactement le même montant que la fonction scalaire |
| `test.t_FAO56_Exemple8_Rayonnement` | FAO-56, exemple 8 : 3 septembre, latitude 20° Sud -> Ra = 32,2 MJ/m²/jour |
| `test.t_Graphe_CoherentAvecCTE` | deux technologies (tables de graphe / CTE récursive) doivent trouver les mêmes ouvrages en aval |
| `test.t_Graphe_ImpactPanneStationCasablanca` |  |
| `test.t_Graphe_ProvenanceSecteurAnfa` |  |
| `test.t_IA_ImportJSONPrevisions` |  |
| `test.t_ILI_FormuleIWA` | Lm = 100 km, Nc = 1 000, Lp = 10 km, P = 3 bar = 30,6 m -> UARL = (1 800 + 800 + 250) x 30,6 = 87 210 L/j |
| `test.t_KPI_TauxRemplissageCoherent` |  |
| `test.t_Mix_OrdreDeMeriteEtCapacites` | une source plus chère n'est utilisée pour l'eau potable que si les moins chères sont saturées |
| `test.t_MonteCarlo_RefuseDansUneTransaction` |  |
| `test.t_Nappe_RegressionLineaire` | nappe fictive dont le niveau baisse exactement de 1 m par an : la pente estimée doit valoir 1,000 |
| `test.t_Notification_AlerteCritiqueRoutee` |  |
| `test.t_Notification_FiltreNiveauEtRegion` |  |
| `test.t_Orchestrateur_ToutesLesEtapesReussissent` |  |
| `test.t_PlanHebdomadaire_7Jours` |  |
| `test.t_Projection_NombreDeJours` |  |
| `test.t_Qualite_FonctionNonConformites` |  |
| `test.t_Rationnement_BarrageCritique` |  |
| `test.t_Rejeu_IdempotentAvecTourneesEtNotifications` | régression : le rejeu supprime ses anciennes décisions, y compris quand des tournées et des |
| `test.t_Saisie_ConsommationEnDouble` |  |
| `test.t_Saisie_PluieInvalide` |  |
| `test.t_Scenario_RefuseDansUneTransaction` |  |
| `test.t_Securite_MasquageDonneesPersonnelles` |  |
| `test.t_Securite_RLS_DecideurRegional` | jointure avec le référentiel : le décideur doit pouvoir lire ref.Region (régression du scénario 16) |
| `test.t_SPI_CategoriesOMM` |  |
| `test.t_SPI_PluieNormaleDonneZero` | région fictive : normale 90 mm/mois ; pluie observée = exactement la normale journalisée -> SPI = 0 |
| `test.t_Tournees_RespectentLesHeures` | état maîtrisé : on part d'une file vide (annulé à la fin du test) |
| `test.t_Transferts_RespectentCapaciteEtCourbe` |  |
| `test.t_Trigger_AlerteCrue` |  |
| `test.t_Trigger_AnalyseEnAttenteLabo` |  |
| `test.t_Trigger_ContaminationOuvreIntervention` |  |
| `test.t_Trigger_InterventionNonReouvrable` |  |
| `test.t_Trigger_SuppressionHistoriqueBloquee` |  |
| `test.t_Trigger_Surconsommation` |  |

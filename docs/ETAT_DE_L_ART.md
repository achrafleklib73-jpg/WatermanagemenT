# État de l'art : ce que disent les recherches et ce que SIGIE en retient

Cette page relie chaque fonctionnalité de SIGIE à des travaux publiés ou à des référentiels
professionnels. Elle indique aussi ce qui reste une **simplification** : le projet est académique
et repose sur des données simulées. Les sources ont été consultées en novembre 2026.

---

## 1. Prévision de la demande en eau par Deep Learning

| Constat de la littérature | Ce que SIGIE en fait | Où |
|---|---|---|
| Une revue critique (Fu et al., *Water Research*, 2022) juge le Deep Learning appliqué à l'eau urbaine encore **précoce** : la plupart des études utilisent des réseaux de référence, des données synthétiques ou des pilotes. Elle cite l'**explicabilité** parmi les défis ouverts. | Chaque réseau est comparé à des méthodes simples. Les données sont explicitement présentées comme synthétiques. L'importance des variables est mesurée par permutation. | `ia/explicabilite.py`, onglet *IA* |
| Une étude de 2024 sur 10 secteurs de distribution du nord-est de l'Italie (prévision à 24 h) rapporte que les **Transformers** réduisent l'erreur absolue moyenne d'environ **15 %** par rapport aux LSTM encodeur-décodeur. | Prévision à 7 jours par un **Transformer encodeur** (attention multi-têtes, encodage de position appris). | `ia/taches/horizon.py`, `ia/modeles.py` |
| La prévision **multi-pas** est peu explorée : la plupart des travaux prévoient un seul pas, et le multi-pas se fait souvent par itération (Hao, Cominola, Castelletti, 2024 ; UWDFNet, 2024). | Prévision **directe** de J+1 à J+7, sans itération, avec l'erreur rapportée pour chaque horizon. | `TRANSFO_CONSO_7J` |
| Des hybrides (ondelettes-CNN-LSTM) battent ANN, Conv1D, LSTM et GRU en mono- et multi-pas (2023). | Non implémenté : piste d'amélioration. | — |
| Contre-point : avec peu de données, des méthodes **simples** peuvent battre le Deep Learning (étude iranienne sur la demande mensuelle). | Ridge, méthodes naïve et saisonnière, régression logistique et règles métier servent systématiquement de références. Le verdict est affiché même quand le réseau perd. | Registre `ia.Modele` / `ia.Entrainement` |

**Prévision probabiliste.** La régression quantile donne directement des intervalles de prévision
(Papacharalampous et Langousis, 2021). Un mémoire de TU Delft (2024) compare régression quantile,
réseaux à densité de mélange et régression quantile conforme sur 10 districts de Ferrare. Le modèle
linéaire y est souvent le plus précis. → SIGIE entraîne le Transformer avec la **perte « pinball »**
sur les quantiles 10/50/90. Une couche garantit q10 ≤ q50 ≤ q90 par construction. La **couverture**
réelle de l'intervalle est mesurée au test, avec 80 % visés. Le quantile 90 sert au **plan de
dessalement prudent**.

## 2. Pertes d'eau : bilan IWA et indicateur ILI

| Constat | Ce que SIGIE en fait | Où |
|---|---|---|
| Le groupe de travail Pertes d'eau de l'**IWA** a normalisé le bilan d'eau (pertes réelles et pertes apparentes). | Vue « bilan d'eau » par secteur : volume entrant, consommation facturée, pertes apparentes, pertes réelles. | `distrib.vw_BilanEauIWA` |
| **ILI = CARL / UARL**, avec UARL (L/j) = (18·Lm + 0,8·Nc + 25·Lp)·P (Lm : km de conduites, Nc : branchements, Lp : km de conduites privées, P : pression en m). | Fonction `distrib.fn_ILI`, testée sur un cas calculé à la main (ILI = 2,00). | `11_modules_avances.sql`, test `t_ILI_FormuleIWA` |
| ILI = 1 est le minimum théorique ; le seuil européen de référence est **1,5**. | Seuil 1,5 = « excellent ». Les autres seuils (4 et 8) sont **des choix du projet**, paramétrables dans `ref.Parametre`. | `ILI_EXCELLENT`, `ILI_ACCEPTABLE`, `ILI_FAIBLE` |
| Limites : la formule UARL vient de réseaux bien entretenus. Une étude éthiopienne (2024) obtient des ILI irréalistement bons ; une étude allemande souligne la qualité des données d'entrée. | L'ILI est présenté avec le rendement et les pertes par branchement, jamais seul. | Onglet *Réseau & fuites* |

## 3. Sécheresse : indice SPI

| Constat | Ce que SIGIE en fait |
|---|---|
| L'**OMM** recommande le **SPI** (Standardized Precipitation Index) à tous les services météorologiques (Déclaration de Lincoln ; guide OMM n° 1090, 2012). | `hydro.fn_SPI` sur 1 et 3 mois, vue `hydro.vw_IndiceSPI`, indicateur `SPI_3_MOIS`, graphique de l'onglet *Planification*. |
| Le SPI ajuste les cumuls de pluie à une loi (souvent **gamma**) sur un long historique, puis les standardise. En dessous de −1 : sécheresse ; au-dessus de +1 : excédent. | **Simplification assumée** : faute de 30 ans d'historique, on utilise une approximation **normale** (moyenne = normales mensuelles journalisées, écart-type = coefficient de variation paramétrable). Les catégories suivent McKee et al., reprises par l'OMM. |
| Limite : le SPI ne tient compte ni de l'intensité des pluies ni du ruissellement. | Il est complété par l'indice de remplissage des barrages, l'autonomie et la tendance des nappes. |

## 4. Pertes apparentes : compteurs anormaux et fraude

| Constat | Ce que SIGIE en fait |
|---|---|
| Une revue de 32 articles (2016-2023) sur la détection d'anomalies en télérelève de l'eau montre que les métriques usuelles sont F1, précision et rappel. Elle souligne trois difficultés : **données non étiquetées**, déséquilibre des classes, faux positifs. | L'**autoencodeur** apprend sans étiquette, avec un apprentissage robuste (on écarte les 5 % de profils les moins typiques puis on réapprend). Il est évalué contre une vérité terrain que le modèle ne voit jamais. |
| Autoencodeurs LSTM sur télérelève (Windhoek, 2024 : petits jeux de données, augmentation utile) ; autoencodeurs CNN-LSTM pour la fraude en électricité ; autoencodeurs variationnels récurrents. | Autoencodeur dense sur **24 mois de factures** (adapté à une donnée mensuelle), segmentation par k-means dans l'espace latent. |
| Dans l'eau, fuites, saisonnalité et pannes de compteur peuvent ressembler à de la fraude. | Interprétation de la **forme** de l'écart (compteur bloqué, fraude, fuite après compteur, atypique), contrôles **priorisés par enjeu financier**. Résultat clé : la règle « 3 derniers mois contre l'an dernier » plafonne à 66 % des anomalies, l'autoencodeur les classe toutes en tête. |

## 5. Contexte marocain (données de cadrage)

- **PNAEPI 2020-2027** (programme national d'approvisionnement en eau potable et d'irrigation) :
  143 milliards de dirhams selon la presse, avec de nouveaux barrages, le dessalement et les transferts.
  Les montants et capacités **diffèrent selon les sources**, d'où l'emploi d'ordres de grandeur uniquement.
- **Autoroute de l'eau Sebou → Bouregreg** : environ 950 millions de m³ transférés depuis 2023 selon
  plusieurs sources ; une 2e phase vers l'Oum Er-Rbia est annoncée. → SIGIE modélise des **courbes de
  gestion** et un **optimiseur de transferts**. Les liaisons de la démonstration sont **hypothétiques**.
- **Dessalement** : la grande station de Casablanca est annoncée pour 2027. Les capacités nationales
  citées varient d'une source à l'autre.
- Le ministre évoque aussi les **pertes dans les réseaux vieillissants** et l'**envasement** des barrages.
  Le premier point est couvert par le bilan IWA et la détection de fuites ; l'envasement est une
  perspective (capacité utile décroissante).

## 5 bis. Version 2.2 : agriculture, envasement, coûts, risque

| Constat | Ce que SIGIE en fait | Où |
|---|---|---|
| La méthode de référence pour les besoins en eau des cultures est celle de la **FAO (bulletin n° 56)**. Elle calcule le rayonnement extraterrestre Ra à partir de la latitude et du jour de l'année. L'équation de **Hargreaves** estime l'ET0 quand seules les températures sont disponibles. | `hydro.fn_RayonnementExtraterrestre` (validé sur l'**exemple 8 de la FAO** : 3 septembre, 20° Sud, Ra = 32,2 MJ/m²/j) et `hydro.fn_ET0_Hargreaves`. Besoin brut = (Kc × ET0 − pluie efficace) / efficience. | `11_modules_avances.sql`, test `t_FAO56_Exemple8_Rayonnement` |
| Le **PNEEI** (programme national d'économie d'eau en irrigation) vise la conversion d'environ **550 000 ha** au goutte-à-goutte et **1,4 milliard de m³** économisés par an. Les projets mesurent **25 à 35 %** d'économie, mais des chercheurs (Molle) doutent que ces gains se traduisent en économies réelles au niveau du bassin. | Économie théorique de la conversion au goutte-à-goutte par périmètre, présentée comme un **potentiel**, avec la mise en garde de la littérature. | `distrib.fn_BesoinsIrrigation`, onglet *Agriculture & énergie* |
| L'**envasement** fait perdre environ **0,5 % de la capacité de stockage par an** (50 à 75 Mm³/an selon les sources et les années). | Capacité perdue depuis la mise en service, projection à 20 ans, années avant la perte de la moitié de la capacité. | `hydro.vw_Envasement` |
| La gestion d'un barrage en période de crue consiste à libérer de la capacité **avant** l'arrivée de l'eau. | Lâchers préventifs calculés sur la **borne haute** (quantile 90 %) de la prévision d'apport de l'IA. | `pilotage.sp_RecommanderLachersPreventifs` |
| Une seule simulation ne dit pas le risque : il faut une **distribution** de futurs possibles. | Simulation **Monte-Carlo** : N tirages de la météo, chacun annulé, d'où la probabilité de passer sous le seuil critique et les percentiles du remplissage. | `pilotage.sp_MonteCarloSecheresse` |

**Limites assumées.**
- Hargreaves utilise ici un écart Tmax − Tmin **paramétré** (12 °C), car seule la température moyenne est simulée.
- Les surfaces irriguées, les coefficients culturaux, les coûts par source et le facteur CO₂ du réseau électrique sont **indicatifs** et paramétrables dans `ref.Parametre`.
- L'optimisation du mix est un ordre de mérite sur une journée. Une optimisation pluriannuelle (programmation dynamique ou linéaire) est une perspective.
## 5 ter. Version 2.3 : choix méthodologiques

| Choix | Justification | Où |
|---|---|---|
| **Apprentissage résiduel** pour les apports (prédire la variation depuis la veille) | La revue de Fu et al. rappelle que des méthodes simples battent souvent le Deep Learning sur ce type de séries. Un tirage l'a confirmé : les trois réseaux faisaient moins bien que « demain = aujourd'hui ». En partant de la persistance, le réseau n'apprend que la correction (pluie, fonte). C'est l'idée des connexions résiduelles. | `ia/taches/apports.py`, test `TestApportsResiduel` |
| **Validation croisée temporelle** (origine glissante, 3 périodes) | Un seul découpage peut être chanceux ; l'ordre chronologique est conservé (pas de mélange aléatoire de séries temporelles). | `consommation.validation_croisee_temporelle` |
| **Seuil de dérive adaptatif** (95e centile des erreurs glissantes) | Une saison plus difficile n'est pas une dérive : on compare l'erreur récente à la variabilité **historique** du modèle et non à une moyenne. | `ia.vw_DeriveModeles` |
| **Tables de graphe** + `SHORTEST_PATH` | Alternative native à la CTE récursive pour les réseaux. Les deux sont confrontées par un test. | `distrib.sp_CheminsDepuis` |
| File de notifications « **outbox** » (`UPDLOCK, READPAST`) | Patron classique des files d'attente en base relationnelle : plusieurs consommateurs sans doublon ni blocage. | `pilotage.sp_EnvoyerNotifications` |
| **Fonction table inline** plutôt que scalaire | Les fonctions scalaires s'exécutent ligne par ligne. Le Query Store l'a montré sur la facturation (65 000 appels) ; la version inline est 16 fois plus rapide, pour des montants identiques (test). | `distrib.fn_MontantFactureTable` |
## 6. Ce qui reste hors périmètre (perspectives argumentées)

| Piste | Pourquoi elle est pertinente | Pourquoi elle n'est pas faite ici |
|---|---|---|
| Réseaux de neurones sur graphes pour **localiser** une fuite | Exploitent la topologie du réseau et les capteurs de pression | Données de capteurs horaires et modèle hydraulique nécessaires |
| Apprentissage par renforcement pour les lâchers de barrage | Optimise des politiques sur plusieurs années | Nécessite un simulateur validé et des contraintes réglementaires |
| SPI exact (loi gamma) | Norme OMM | 30 ans d'historique de pluie |
| Régression quantile conforme | Intervalles calibrés en ligne (TU Delft, 2024) | Extension directe du Transformer actuel |

---

## Sources

- Fu, G. et al. (2022). *The role of deep learning in urban water management: A critical review*. Water Research. [ore.exeter.ac.uk](https://ore.exeter.ac.uk/repository/handle/10871/130638)
- Hao, W., Cominola, A., Castelletti, A. (2024). Environ. Res.: Infrastruct. Sustain. 4 035005. [PDF](https://re.public.polimi.it/bitstream/11311/1281932/1/Hao_2024_Environ._Res.__Infrastruct._Sustain._4_035005.pdf)
- UWDFNet (2024), *Enhancing accuracy and interpretability of multi-steps water demand prediction…* [PMC11639584](https://www.ncbi.nlm.nih.gov/pmc/articles/PMC11639584/)
- Wavelet-CNN-LSTM (2023). Frontiers of Environmental Science & Engineering. [Springer](https://link.springer.com/content/pdf/10.1007/s11783-023-1622-3.pdf)
- Prévision de la demande et Transformers sur secteurs de distribution (2024). [Engineering Proceedings, vol. 69](https://www.mdpi.com/2673-4591/69/1/41/htm)
- Papacharalampous, G., Langousis, A. (2021). *Probabilistic water demand forecasting using quantile regression algorithms*. [arXiv:2104.07985](https://arxiv.org/abs/2104.07985v1)
- *Exploring Probabilistic Short-Term Water Demand Forecasts at District Level Using Neural Networks* (TU Delft, 2024). [Dépôt TU Delft](https://repository.tudelft.nl/record/uuid:260c9ac1-70e2-4b30-a19d-8e762534b01f)
- Revue des méthodes probabilistes en hydrologie (pinball loss). [arXiv:2206.08998](https://arxiv.org/pdf/2206.08998)
- IWA Water Loss Specialist Group, *Position statement* (2022). [PDF](https://iwa-network.org/wp-content/uploads/2022/03/IWA-Water-Loss-SG-position-statement-March-2022-1.pdf)
- ILI (définition, variante journalière) : [Autodesk Info360](https://help.autodesk.com/cloudhelp/ENU/INF360I-UserGuide/files/GUID-9EAF65E8-2C26-45AC-863B-9A160EA21EEA.htm) ; DVGW, projet ILIBAH. [PDF](https://www.dvgw.de/medien/dvgw/forschung/berichte/w202310-ilibah-kurzfassung-EN.pdf) ; étude éthiopienne (2024). [ZEDE](https://ejol.aau.edu.et/index.php/ZEDE/article/download/10184/8229)
- OMM (2012), *Standardized Precipitation Index User Guide* (n° 1090). [droughtmanagement.info](https://www.droughtmanagement.info/literature/WMO_standardized_precipitation_index_user_guide_ar_2012.pdf) ; fiche SPI de l'Observatoire européen de la sécheresse. [Copernicus](https://drought.emergency.copernicus.eu/data/factsheets/factsheet%5Fspi.pdf) ; [NCAR Climate Data Guide](https://climatedataguide.ucar.edu/climate-data/standardized-precipitation-index-spi)
- Détection d'anomalies en télérelève : LSTM-autoencodeur (TU Dresden, 2024). [Notice](https://fis.tu-dresden.de/portal/en/publications/enhancing-anomaly-detection-in-smart-water-metering-networks-with-lstmautoencoder-and-data-augmentation-techniques(3d478479-6978-4f3b-a27e-b8f593ba2944).html) ; revue systématique. [Notice](https://fis.tu-dresden.de/portal/en/publications/machine-learning-applications-for-anomaly-detection-in-smart-water-metering-networks(4a80b93b-0e30-4aad-ad35-0b3d1fdbcccb).html) ; autoencodeurs pour la fraude électrique (UTS). [Thèse](https://opus.lib.uts.edu.au/rest/bitstreams/cdf0a0ff-5058-43de-8c82-7869eb0515ef/retrieve) ; autoencodeurs récurrents variationnels. [arXiv:2206.07519](https://arxiv.org/pdf/2206.07519)
- FAO (1998), *Crop evapotranspiration*, bulletin d'irrigation et de drainage n° 56, chapitre 3. [FAO](https://www.fao.org/4/X0490e/x0490e0k.htm) ; mise en œuvre de référence de Ra et Hargreaves. [Paquet R FAO56](https://search.r-project.org/CRAN/refmans/FAO56/html/ETo_Hrg.html)
- PNEEI : [Banque mondiale (2019)](https://www.worldbank.org/en/results/2019/10/16/moroccan-farmers-save-water-on-irrigation-and-increase-agricultural-production) ; [BEI, fiche d'achèvement](https://www.eib.org/attachments/registers/165621614.pdf) ; [JICA, évaluation](https://www2.jica.go.jp/en/evaluation/pdf/2020_0905755_4_f.pdf) ; [Molle, document de travail G-Eau](https://www.g-eau.fr/images/PRODUCTION/working-papers/Conflicting_Policies_in_Morocco_Final_MOLLE.pdf)
- Envasement : [Morocco World News (2022)](https://www.moroccoworldnews.com/2022/06/349522/siltation-causes-moroccan-dams-to-lose-70-million-cubic-meters-of-water) ; [MDPI Sustainability 18(4) 1953](https://www.mdpi.com/2071-1050/18/4/1953) ; [Lahlou, IAHS](https://iahs.info/uploads/dms/10467.491-500-236-Lahlou.pdf)
- Maroc : interconnexion Sebou–Bouregreg. [Le Matin](https://lematin.ma/nation/interconnexion-des-bassins-du-sebou-et-du-bouregreg-380mm-deau-achemines/240459) ; stratégie multi-sources. [North Africa Post](https://northafricapost.com/95327-morocco-bets-on-a-multi-source-water-mix-to-beat-drought-and-supply-gaps.html) ; station de Casablanca. [Le360](https://en.le360.ma/society/morocco-says-casablanca-desalination-plant-to-begin-operating-in-february-2027_VOR5BMALOVGVFKGCUQNMWTTIPA/) ; [Guide commercial (trade.gov)](https://www.trade.gov/country-commercial-guides/morocco-water) ; [TelQuel](https://telquel.ma/2026/10/22/op-ed-is-morocco-ready-for-the-next-decade-of-water-challenges_2011972)

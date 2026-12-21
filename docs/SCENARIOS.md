# Scénarios de démonstration — `database/12_scenarios_demo.sql`

Chaque scénario s'exécute seul (sélectionner le bloc puis l'exécuter dans VS Code / SSMS). Ceux qui écrivent
des données sont enveloppés dans une transaction **annulée** : la base reste intacte. Les mêmes situations
sont visibles dans la plateforme web (`py -3.11 dashboard\app.py`).

| # | Sous-partie | Scénario | Ce qu'il montre | Onglet web |
|---|---|---|---|---|
| 1 | 5.1 | **Crise de pollution** : un panache salin et organique arrive sur la sonde de l'aval industriel | intégration JSON des mesures, traitement de la nuit, incident, source présumée, propagation vers la retenue et le captage, alertes, inspection de la source, prélèvement renforcé | Pollutions et traçage |
| 2 | 5.1 | **Exercice « et si »** : la tannerie déverse deux fois sa charge pendant 2 jours | concentrations prévues à chaque point, dépassements des seuils d'eau brute, date d'arrivée au captage, décision (fermeture, ajustement, surveillance) | Simulateur de déversement |
| 3 | 5.1 | **D'où peut venir une pollution ?** | graphe hydraulique : sources en amont du captage, distance et temps de transfert (`MATCH`, `SHORTEST_PATH`) | Vue d'ensemble |
| 4 | 5.1 | **État de la ressource** | indice CCME, carte des nitrates et du chrome, état trophique de la retenue, validation des sondes par le laboratoire, performance de la détection | Surveillance, Eutrophisation |
| 5 | 5.2 | **Réglage de la station** par eau d'orage | même eau brute, deux réglages comparés dans le jumeau numérique : turbidité, chlore, THM, aluminium, pesticides, coût | Station (simulateur) |
| 6 | 5.2 | **Bilan de l'optimisation** | coût et jours hors objectif : opérateur, règle, IA ; énergie, réactifs, disponibilité ; conformité ; plan d'anticipation | Station |
| 7 | 5.2 | **Traçabilité jusqu'au robinet** (secteur SECT-C) | chemin de l'eau, lots de production, pollutions amont, chlore mesuré et attendu, analyses au robinet | Traçabilité |
| 8 | 5.2 / IA | **Maintenance et modèles** | état des équipements (vibration, tendance, score de l'autoencodeur), tableau des 8 modèles avec leur verdict | Maintenance, Modèles d'IA |
| 9 | Base | **Sécurité et exploitation** | rôles et RLS démontrés par `EXECUTE AS`, masquage, historique temporel de la norme PFAS, état de santé de la base | — |

## Déroulé conseillé pour la soutenance (10 minutes)

1. **Vue d'ensemble** (1 min) : le bassin de la source au robinet, les indicateurs.
2. **Scénario 1** (2 min) : la crise de pollution de bout en bout.
3. **Simulateur** (1 min) : changer la source et l'intensité devant le jury.
4. **Eutrophisation et microbiologie** (1 min) : anticipation à 7 jours, risque E. coli avant le laboratoire.
5. **Station** (2 min) : recommandation de l'IA contre l'opérateur, anticipation 5.1 → 5.2.
6. **Traçabilité** (1 min) : un secteur, un jour, toute l'histoire de l'eau.
7. **Modèles d'IA** (2 min) : chaque modèle comparé honnêtement à sa référence.

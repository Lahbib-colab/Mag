# Mag — Metifab

![Version iOS](https://img.shields.io/badge/dynamic/yaml?url=https%3A%2F%2Fraw.githubusercontent.com%2FLahbib-colab%2FMag%2Fmain%2Fios-native%2Fproject.yml&query=%24..MARKETING_VERSION&label=Version%20iOS&color=blue) ![Build](https://img.shields.io/badge/dynamic/yaml?url=https%3A%2F%2Fraw.githubusercontent.com%2FLahbib-colab%2FMag%2Fmain%2Fios-native%2Fproject.yml&query=%24..CURRENT_PROJECT_VERSION&label=Build&color=blue) ![Compilation](https://github.com/Lahbib-colab/Mag/actions/workflows/build-ios-native.yml/badge.svg)

Application ERP atelier/magasin (PWA mono-fichier) + enveloppe iOS.

- `ios/Metifab/Resources/index.html` : l'application (copie de `liste-pieces-magasin-V4.html`).
- `ios/` : projet iOS (SwiftUI + WKWebView), généré avec XcodeGen (`ios/project.yml`).
- `.github/workflows/build-ios-ipa.yml` : compile sur un runner macOS et publie `Metifab-unsigned.ipa` en artefact.

## Obtenir l'IPA
Onglet **Actions → Build iOS IPA → Run workflow**, puis télécharger l'artefact `Metifab-ipa`.

## Installer sur iPhone
L'IPA n'est **pas signé** : il faut le signer avec votre compte Apple (AltStore, Sideloadly, ou
`Apple Configurator`/Xcode). Une distribution TestFlight/App Store exige un compte Apple Developer
(certificat + profil) à ajouter en secrets GitHub.

## Mettre à jour l'app
Remplacer `ios/Metifab/Resources/index.html` par la dernière version, puis pousser.

## App iOS native (SwiftUI) — `ios-native/`
Scan QR/codes-barres, gestion des emplacements (racks, niveaux, pièces, QR à imprimer), plan 2D, plan 3D (SceneKit)
et itinéraires (pièce unique ou tournée de picking, multi-étages). Importe la sauvegarde JSON de la PWA Metifab.
Workflow : `Build iOS native IPA` → artefact `MetifabNative-<version>-build<numéro>`.

## Éditeur de plan web (PC)

`docs/plan-editor.html` est un éditeur de plan autonome (un seul fichier, aucune dépendance, fonctionne hors ligne) pour modifier plus confortablement le plan depuis un PC.

- **Utilisation locale** : télécharger le fichier et l'ouvrir dans Chrome, Edge ou Firefox.
- **En ligne** : <https://lahbib-colab.github.io/Mag/docs/plan-editor.html>
- **En direct avec l'iPhone (Wi-Fi ou USB)** : dans l'app, Réglages > Éditer le plan depuis un PC. L'iPhone sert l'éditeur sur le réseau local ; ouvrir l'adresse affichée dans le navigateur du PC et saisir le code. Le plan se synchronise dans les deux sens, sans passer par Internet. L'app doit rester ouverte. La liaison n'est pas chiffrée (HTTP local) : à utiliser sur un réseau de confiance.
- **Import** (bouton « Importer… » ou glisser-déposer) : sauvegarde JSON (remplacer ou ajouter ses étages), JSON collé, adresse URL, éléments depuis un CSV (`id;label;type;x;y;w;h;rot` en mètres), image de fond à décalquer.
- **Import / export** : l'import lit `sauvegarde-metifab.json` (export de l'app ou de la PWA). « Exporter > Sauvegarde JSON » produit le même format, à réimporter dans l'app. Le plan, les bacs et l'emplacement des articles sont modifiés ; tout le reste du fichier est conservé tel quel. Exports PNG, SVG et impression PDF aussi.
- **Fonctions** : étages, pièces, racks (même dimension, accolés, plaqués aux murs, allées égales), portes, fenêtres, quais et monte-charge accrochés aux murs, cotes, aimantation, annuler/rétablir, enregistrement automatique dans le navigateur.
- **Série de racks** : nombre de racks par lettre (A : 8, B : 8, C : 5…), dos à dos ou séparés, avec aperçu ; tout est créé et numéroté en une fois.
- **Noms** : A01 est suivi de A02, B01 de B02. Renommer ou renuméroter un rack met à jour ses étagères, ses bacs et l'emplacement de ses articles.
- **Bacs** : 5 colonnes et 3 hauteurs par étagère, plusieurs articles par bac, glisser-déposer, transfert vers un autre rack.
- **Contenu** : nombre d'articles sur chaque rack, détail au survol et dans le panneau du rack, bouton « Articles » pour la liste complète.
- **Racks à jour** : tout article ayant un emplacement (liste et codes mémorisés) rejoint automatiquement un bac de son étagère, sans être ajouté à la liste à récupérer. Les racks désignés par des articles mais absents du plan peuvent être créés en un clic (« Articles »).
- **Verrouillage** : « Tout verrouiller » protège le plan de tous les étages ; les bacs et les articles restent modifiables.
- **Raccourcis** : N (rack suivant), B (bacs du rack), Suppr, Ctrl+Z/Y, Ctrl+D, Ctrl+C/V, R (pivoter), flèches (décaler), molette (zoom), clic droit ou Espace+glisser (déplacer la vue).

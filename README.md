# Mag — Metifab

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
Workflow : `Build iOS native IPA` → artefact `MetifabNative-ipa`.

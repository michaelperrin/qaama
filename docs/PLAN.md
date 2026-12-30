# Qaama — plan de reconstruction d'une appli d'édition photo type Photomator

Statut : plan initial (29 octobre 2026). Projet au long cours, sans contrainte de délai.

## 1. Objectif

Créer une application macOS native en Swift d'édition photo non destructive, avec une
vraie gestion de bibliothèque (dossiers locaux + photothèque Apple), en s'appuyant au
maximum sur les frameworks Apple. Photomator (installé sur le poste) sert de référence
fonctionnelle et d'objet d'étude via le MCP REA.

Démarche : étudier → spécifier → POC → MVP → extensions, par petites étapes validées.

## 2. Ce que la reconnaissance REA a déjà appris (29/10/2026)

Cible étudiée : `/Applications/Photomator.app`, version 3.4.15 (build 20260717.1342),
macOS 13 minimum, 672 Mo, sandboxée, copyright Apple Inc.

### 2.1 Architecture observée

| Couche Photomator | Taille | Rôle (observé / inféré) | Frameworks Apple utilisés |
|---|---|---|---|
| `Photomator` (exécutable) | 220 Ko | coquille, tout est dans les frameworks | AppKit |
| `PXMPro` | 360 Mo | l'appli elle-même + 14 modèles Core ML | SwiftUI, AppKit, PhotosUI, MapKit, PDFKit, ImagePlayground, TipKit, StoreKit, AVKit |
| `PTFoundation` | 43 Mo | moteur image : noyaux Core Image compilés en Metal (`PTCIKernels.ci.metallib`), RAW (`PTCIRAWFilterMaker`) | Core Image, Metal, MPS, Vision, Core ML, Core Data, Photos |
| `PTPhotoKit` | 36 Mo | la bibliothèque : navigateur Photos + navigateur fichiers | Photos, QuickLookThumbnailing, SwiftUI, AVKit |
| `PXMEngine` | 5 Mo | rendu/compositing | Metal, SceneKit, VideoToolbox |
| `PTImageIO` | 3,5 Mo | import/export | ImageIO, PDFKit, UniformTypeIdentifiers |
| `PDFEngine`, `PSDEngine`, `SVGEngine` | ~3 Mo | formats annexes | ImageIO, CoreText |
| `PTPaintTools`, `PTPaintSelection`, `PTObjectRemoval` | < 1 Mo | pinceaux, sélection, suppression d'objets (shaders Metal) | Metal, Core Image |
| `ExtendedRAWSupport.xpc` | 32 Ko | service XPC isolant le décodage RAW | — |
| `Add to Photomator.appex` | 48 Ko | extension de partage | — |

Points notables :

- UI en code (SwiftUI + AppKit), un seul nib : pas de storyboard à imiter.
- Fichiers source visibles dans `PTPhotoKit` : `PTBrowserDataController(+Photos, +Files,
  +Scan, +Caching, +Filter)`, `PTFilesLibrary`, `PTLinkedPhotoFile`,
  `PTPhotosBrowserData(+Fetch, +Sidecar, +URLPairing)`, `PHAsset+LinkedFiles`,
  `PHPhotoLibrary+Albums`. La bibliothèque est donc un contrôleur unique avec deux
  sources (Photos, fichiers), un cache, un filtre, et un appariement fichier ↔ sidecar.
- Édition non destructive dans Photos via `PHAdjustmentData` /
  `PHContentEditingInput` / `PHAssetChangeRequest` (confirmé par les symboles).
  Côté fichiers : sidecar XMP déclaré (`com.seriflabs.xmp`) et format document propre.
- Formats ouverts : JPEG, JPEG 2000, JPEG XL, PNG, TIFF, RAW (`public.camera-raw-image`),
  GoPro GPR, HEIC/HEIF, AVIF, Radiance HDR, OpenEXR, dossiers.
- Modèles Core ML embarqués : SuperResolution, NoiseReduction, NoiseAnalysis,
  SkyDetection, AutoCrop, HorizonDetection, ObjectDetection, MaskRefinement,
  Decontamination, ColorFixing, Deposterize(+Analysis), ImageAnalysis.
- Entitlements : sandbox, photothèque (lecture/écriture), fichiers choisis par
  l'utilisateur, iCloud Documents, App Groups, réseau client, impression.

### 2.2 Ce que REA pourra encore apporter, étape par étape

- Inventaire des ajustements et de leurs paramètres (noms, plages, ordre du pipeline)
  via `analyze_swift_types` / `search_strings` sur `PTFoundation` et `PXMPro`.
- Compréhension du modèle de bibliothèque (scan de dossiers, appariement RAW+JPEG,
  sidecars, cache de vignettes) via décompilation ciblée de `PTPhotoKit`.
- Observation de l'UI réelle (`observe_native_ui`, `capture_native_ui_scenario`) pour
  documenter les flux écran par écran avant de les concevoir.
- Comparaison de versions si Photomator se met à jour en cours de route.
- Hors périmètre (décision du 29/10/2026) : décompilation et analyse de types Swift.

## 3. Limites à connaître dès maintenant

### 3.1 Limites juridiques et éthiques (les plus importantes)

- Photomator appartient désormais à Apple. Le droit français (CPI, art. L122-6-1)
  autorise à **observer, étudier et tester** le fonctionnement d'un logiciel qu'on
  possède, et à le décompiler pour l'**interopérabilité**. Il n'autorise pas à copier.
- Règle du projet (validée le 29 octobre 2026) : **observation et boîte noire
  uniquement, pas de décompilation.** L'exception légale de décompilation ne couvre
  que l'interopérabilité et exclut la création d'un logiciel « fondamentalement
  similaire ». On s'autorise : exécuter et observer l'appli (y compris avec les outils
  d'observation d'UI de REA), lire les ressources livrées en clair, lire les fichiers
  que Photomator produit sur nos propres photos (sidecars), lire la documentation
  Apple. On ne réutilise aucun code, shader `.metallib`, modèle `.mlmodelc`, icône du
  `.car`, chaîne de l'UI ni format propriétaire. La décompilation ne serait envisagée
  que pour un besoin d'interopérabilité documenté (ex. importer des retouches
  Photomator), limitée à ce format et à cet usage.
- Ce qu'on reproduit librement : les idées, l'organisation, les choix de frameworks,
  les comportements observables. L'implémentation est entièrement la nôtre.
- Nom, icône et visuels distincts : pas de confusion possible avec Photomator.

### 3.2 Limites techniques de l'étude

- Sans décompilation, on ne verra ni l'ordre exact du pipeline ni les algorithmes :
  on les redécouvrira par expérimentation (comparaison de rendus) et par la
  documentation Apple. C'est acceptable, et même préférable pour une implémentation
  indépendante.
- Les shaders Metal et les modèles Core ML sont compilés : on sait qu'ils existent
  et à quoi ils servent, pas comment ils marchent.
- Les traitements « ML » maison (super‑résolution, débruitage ML, suppression d'objets,
  remplacement de ciel, décontamination) ne seront **pas reproductibles à l'identique**.
  On les remplacera par les API publiques d'Apple (Vision, Core Image, Image
  Playground) ou par des modèles open source convertis en Core ML, avec une qualité
  différente.

### 3.3 Limites de la plateforme

- Xcode 27.1 est installé. Signature avec un compte Apple
  gratuit suffisante pour tourner en local ; l'iCloud Drive sync et TestFlight
  exigent le programme développeur payant. On démarre sans iCloud.
- Sans sandbox, l'accès à Photos passe par la permission TCC classique
  (`NSPhotoLibraryUsageDescription`). Avec sandbox, il faut les entitlements et des
  security‑scoped bookmarks pour les dossiers : on sandboxe dès le début pour ne pas
  avoir à revenir dessus.
- Les ajustements enregistrés dans Photos via `PHAdjustmentData` ne sont lisibles que
  par notre appli ; Photos n'affiche que le rendu.
- Pas de compatibilité avec les documents `.photomator` : hors périmètre.

## 4. Choix techniques proposés (à valider)

| Sujet | Choix | Raison |
|---|---|---|
| Cible | macOS 27 minimum, Apple Silicon | poste de dev en 27.2 ; PhotoKit 27 (notes, mots‑clés, légendes), dernières API SwiftUI/Vision/Core Image |
| Langage | Swift 6 (concurrence stricte), Observation | moderne, sûr |
| UI | SwiftUI pour l'ensemble, AppKit ponctuel (`MTKView` du canevas via `NSViewRepresentable`, menus, panneaux) | même mélange que Photomator |
| Rendu | Core Image sur contexte Metal, filtres natifs + `CIKernel` Metal maison si besoin | pipeline non destructif naturel, GPU, RAW via `CIRAWFilter` |
| Bibliothèque Photos | PhotoKit : `PHPhotoLibrary`, `PHCachingImageManager`, `PHFetchResultChangeDetails`, `PHAdjustmentData` | identique à l'approche observée |
| Bibliothèque fichiers | `NSOpenPanel` + security‑scoped bookmarks, scan asynchrone, `QuickLookThumbnailing`, `FSEvents`/`DispatchSource` pour la surveillance | sandbox‑compatible |
| Persistance | SQLite via GRDB derrière `CatalogStore` (index de bibliothèque, décidé le 29/10/2026), aperçus en cache disque ; recette d'édition en JSON `Codable` (sidecar à côté du fichier, et `PHAdjustmentData` pour Photos) | lisible, versionnable, testable |
| Import/export | ImageIO (`CGImageSource`/`CGImageDestination`), métadonnées EXIF/IPTC/XMP conservées | natif, tous formats |
| Analyse d'image | Vision (horizon, sujet/masque de premier plan, saillance, personnes), Core Image (auto‑enhance, histogramme) | remplace les modèles maison |
| Structure | monorepo Xcode + paquets SwiftPM locaux : `EditModel`, `RenderEngine`, `LibraryKit`, `ImageIOKit`, `App` | découpage testable, ouvre la porte à iPad plus tard |
| Projet Xcode | généré par **XcodeGen** (`project.yml`) | éditable en texte, diff lisible |

## 5. Feuille de route

### Phase 0 — Cadrage et étude (en cours)

- [x] Reconnaissance initiale de Photomator avec REA (ce document, §2).
- [x] Inventaire fonctionnel de Photomator (sans décompilation) :
      `docs/inventaire-photomator.md`. Reste : flux UI, plages et valeurs par défaut
      des paramètres, points du §7 de l'inventaire (décompilation nécessaire).
- [x] Liste des ajustements et de leurs paramètres (noms ; plages à compléter).
- [x] Choix du §4 validés, décisions au §7.
- [x] Xcode 27.1 (SDK macOS 27), XcodeGen, xcbeautify, swiftformat, exiftool installés.
- [x] Décision : pas de décompilation (cadre légal, §3.1). Ghidra abandonné.
- [ ] Séance d'observation de l'UI de Photomator en marche (REA `observe_native_ui`),
      écran par écran, pour documenter les flux avant de dessiner ceux de Qaama.
- [ ] Expérimentations en boîte noire sur mes propres photos : contenu d'un sidecar,
      où partent note / drapeau / rejet, appariement RAW+JPEG, réglage « Modify
      originals ». Résultats à consigner dans l'inventaire.

### Phase 1 — POC (valider les briques risquées)

But : prouver que les trois briques critiques tiennent, sans soin de l'UI.

- [x] Squelette Xcode (XcodeGen), app SwiftUI sandboxée, cible macOS 27, signature ad hoc,
      paquet `LibraryKit` (29/10/2026).
- [x] **Brique rendu** : ouvrir un JPEG/HEIC/RAW, afficher dans un canevas Metal
      (zoom/pan), 3 curseurs (exposition, contraste, saturation) appliqués en
      temps réel via Core Image, export JPEG. Mesurer la latence sur une image 24–48 Mpx
      et un RAW.
      Fait le 29/10/2026 : paquets `EditModel` (recette JSON versionnée) et `RenderEngine`
      (CIRAWFilter pour les RAW, pipeline Core Image, `MTKView` piloté par `setNeedsDisplay`,
      export JPEG sRGB). Éditeur dans la colonne principale avec pincement, glisser,
      double-clic. Sauvegarde non destructive : sidecar `<fichier>.qaama` pour les dossiers,
      `PHAdjustmentData` + JPEG rendu pour Photos (à vérifier à l'usage).
      Leçon : une `CAMetalLayer` n'affiche rien dans une feuille `.sheet` SwiftUI sur
      macOS 27 (contenu composé hors écran) ; l'éditeur vit donc dans la fenêtre.
      Sortie 8 bits sRGB pour l'instant ; l'EDR (rgba16Float + P3 linéaire) viendra plus tard.
- [ ] **Brique Photos** : demander l'accès, afficher une grille des photos récentes
      (`PHCachingImageManager`), ouvrir une photo dans le canevas, réécrire un
      ajustement dans Photos via `PHAdjustmentData` et le relire.
      Fait le 29/10/2026 : accès, grille de toute la photothèque, vue pleine taille,
      note par étoiles native (PhotoKit 27, touches 0–5), suivi des changements de la
      photothèque, mesure du temps de listage (journal `OSLog`, sous-titre de fenêtre).
      Mesuré : 74 000 photos listées en 2,8 s ; la notation rafraîchit la liste de façon
      incrémentale (avant : reconstruction complète, ~1,5 s de latence perçue).
      `PHAdjustmentData` écrit et relu avec la brique rendu (29/10/2026).
      Vignettes des photos modifiées (29/10/2026) : aperçu 2048 px du vrai rendu mis en cache
      (`PreviewCache`, dossier Caches, clé = identifiant + date du sidecar), vignettes découpées
      dedans, reconstruction en arrière-plan si l'aperçu manque. Remise à zéro = suppression du
      sidecar et de l'aperçu ; côté Photos, retour à l'original.
- [ ] **Brique fichiers** : choisir un dossier, le scanner récursivement, afficher les
      vignettes, conserver l'accès au redémarrage (bookmark).
      Fait le 29/10/2026 : barre latérale Photos + dossiers, ajout via `fileImporter`,
      scan récursif (`FileManager` + en-têtes ImageIO : dimensions, orientation, date
      EXIF), vignettes Quick Look, pleine taille via ImageIO (moteur RAW d'Apple),
      signets sécurisés dans `UserDefaults`, protocole `LibrarySource` commun aux deux
      sources. Reste : notes pour les fichiers (sidecar), vérifier le temps de scan et la
      qualité RAW sur les RAF du X-T30.
- [x] Bilan : ce qui marche, ce qui coince, décisions pour le MVP (29/10/2026, ci-dessous).

### Bilan du POC (29/10/2026)

Principe retenu avec Michaël : le POC et le MVP ne sont pas du code jetable. Le projet peut
devenir un vrai logiciel, donc l'architecture, les tests et la réutilisabilité comptent dès
maintenant (règles dans `AGENTS.md`).

**Ce qui marche**

- Photothèque Apple : accès, grille de 74 000 photos, notation native, suivi des changements,
  ouverture de l'original (RAW compris) et sauvegarde non destructive via `PHAdjustmentData`.
- Dossiers : ajout, signets persistants, scan récursif, vignettes Quick Look, sidecar `.qaama`,
  cache d'aperçus du vrai rendu.
- Rendu : Core Image sur Metal, RAW par CIRAWFilter, trois curseurs fluides, export JPEG.
- Masque ciel : faisable avec DETR (Apache 2.0) + segmentation par clic de Vision 27.
- 16 tests unitaires hermétiques sur les modèles, le scanner, le cache, le pipeline et le
  rendu hors écran.

**Ce qui coince (mesuré)**

- Listage complet de la photothèque : 1,6 à 2,8 s, en mémoire, refait à chaque lancement.
- Scan de dossier : 15 à 20 ms par fichier (en-têtes ImageIO), inacceptable au-delà de
  quelques centaines de RAW.
- Sortie 8 bits sRGB seulement (pas d'EDR), pas de notes ni de drapeaux pour les fichiers.
- Une `CAMetalLayer` ne s'affiche pas dans une feuille `.sheet` SwiftUI sur macOS 27.

**Dette d'architecture à rembourser avant d'empiler des fonctions**

1. **Identifiants stables.** `LibraryAsset.id` est le chemin du fichier : un renommage ou un
   déplacement casse le sidecar, le cache d'aperçus et les futures notes. Introduire un
   catalogue persistant (SQLite via GRDB, voir `docs/catalogue.md`) avec un identifiant propre à Qaama, le chemin et une
   empreinte (taille + date + hachage partiel) pour retrouver les fichiers déplacés.
2. **Listage en deux temps.** Lister d'abord (nom, type, dates système), lire les en-têtes
   (dimensions, EXIF) en arrière-plan par lots et les conserver dans le catalogue. Même
   logique côté Photos : index persistant et chargement paresseux de `PHFetchResult`.
3. **Modèle de l'éditeur.** `EditorView` porte encore le chargement, le rendu, la
   sauvegarde et l'export. Extraire un `EditorModel` observable testable, la vue ne gardant
   que l'affichage.
4. **Recette extensible.** `EditRecipe` est un struct à trois champs. Passer à une liste
   ordonnée d'ajustements typés (avec activation, et plus tard masque) avant d'ajouter le
   moindre réglage, pour ne pas migrer le format vingt fois ; le champ `version` existe déjà.
5. **Sidecar = métadonnées, pas seulement recette.** Le fichier `.qaama` doit porter notes,
   drapeaux, mots-clés et recette, versionné, pour les photos hors Photos.
6. **Paquet `ImageIOKit`.** `FileImageLoader` et la lecture d'en-têtes de `FolderScanner`
   vivent dans LibraryKit ; les regrouper dans le paquet prévu, réutilisable par l'éditeur.
7. **Vues.** Découper `AssetGridView` et `EditorView` en composants, ajouter des aperçus
   SwiftUI avec des sources factices (`LibrarySource` est un protocole, c'est facile).

Conception détaillée des fondations de données : `docs/catalogue.md`. Réalisée le 29/10/2026 :
catalogue SQLite (GRDB) derrière `CatalogStore`, sidecar v2 (identifiant, note, drapeau,
mots-clés, recette), listage en deux phases avec identité stable au renommage et au
déplacement (le sidecar suit l'image), notes, drapeaux et mots-clés dans l'interface pour les
dossiers (mots-clés aussi pour Photos, en natif), listage paresseux de Photos (74 000 photos
en 0,7 s, lignes construites à l'affichage). Le 30/10/2026 : recette v2 en calques
d'ajustements typés (point 3), `EditorModel` dans le paquet `EditorKit` avec undo/redo relié
au menu Édition (point 5), vues découpées avec aperçus SwiftUI sur `SampleLibrarySource`
(point 7). Dette d'architecture du bilan POC entièrement remboursée.

**Décisions proposées pour le MVP**

- Ordre : (a) dette 1, 2, 4 et 5 (fondations de données), (b) bibliothèque riche (albums,
  tri, filtres, notes et drapeaux partout), (c) éditeur : pile d'ajustements, balance des
  blancs, hautes lumières/ombres, recadrage, avant/après, undo/redo, (d) masques.
- EDR et couleur P3 : à la reprise du canevas, pas avant.
- Photos reste la référence pour ses propres vignettes et métadonnées ; Qaama n'indexe que
  ce qu'il faut pour trier et filtrer.

### Étude de faisabilité : masque « ciel » (29/10/2026)

Demande de Michaël : vérifier tôt que le masque ciel est faisable sans modèle propriétaire,
avant de poursuivre. Prototype dans `Experiments/sky-mask/`, testé sur 13 photos du dossier
d'essai (JPEG 2 Mpx et 26 Mpx, un RAF).

- **Apple fournit les masques sujet, arrière-plan et personnes** (Vision), et sur macOS 27 une
  segmentation « par clic » (`GenerateIterativeSegmentationRequest`, amorce par point,
  rectangle ou gribouillis, points à inclure/exclure). Pas de classe « ciel » publique.
- **Modèle tiers légal** : `apple/coreml-detr-semantic-segmentation` (Apache 2.0, 85 Mo),
  classes COCO panoptique dont `sky (other)`. Détection automatique correcte sur toutes les
  photos de test, mais masque calculé en 448 × 448 donc bords grossiers.
- **Mesures** : DETR 70 à 110 ms par image après chauffe (3,5 s de chargement + 2,3 s au
  premier appel) ; segmentation par clic 80 ms en 2 Mpx, 130 à 200 ms en 26 Mpx, bords fins,
  ressources téléchargées par le système au premier usage (3,9 s).
- **Conclusion : faisable.** Pipeline retenu pour la phase 3 : DETR trouve le ciel, son masque
  sert d'amorce (gribouillis) à la requête Vision qui affine les bords ; l'utilisateur corrige
  par points inclus/exclus. Le même DETR donne aussi mer, route, herbe, bâtiment, etc. Peau et
  cheveux restent hors de portée sans modèle dédié.

### Étude de faisabilité : pinceau correcteur (9/11/2026)

Demande de Michaël : un outil de retouche en pinceau, de taille réglable, qui efface un objet
« intelligemment », si possible sans modèle d'IA. Prototype dans `Experiments/heal/`, testé sur
six scènes de synthèse de 1200 × 900 (ciel nuageux, herbe, briques, horizon, sable), avec du
grain, faute d'avoir le dossier de photos d'essai.

- **Deux méthodes sans modèle comparées.** (1) Correcteur par source : une zone de même forme
  copiée d'ailleurs, raccordée par une membrane (fusion de Poisson). (2) Remplissage par patchs
  7 × 7 du flou vers le net (Wexler et al. 2007) : chaque patch touchant le trou cherche son
  plus proche semblable autour, chaque pixel du trou prend la moyenne pondérée des propositions,
  la dernière passe ne garde que la meilleure pour conserver texture et grain.
- **Le remplissage par patchs réussit les six scènes**, y compris celles où une source unique
  échoue : objet à cheval sur l'horizon (la source laisse un fantôme flou), fil traversant
  l'image et grande serviette (aucune zone de même forme disponible). Briques réalignées,
  rides du sable prolongées. Défaut : un léger contour visible sur l'herbe et le ciel, qu'une
  membrane fine au bord devrait effacer.
- **Mesures** : 22 à 104 ms en 1200 × 900 ; sur les mêmes scènes agrandies en 17 Mpx, 380 ms
  pour un fil traversant l'image, 390 ms pour un objet de 600 px, 1,1 s pour 1364 × 1044 px.
  Le calcul ne porte que sur les alentours du trou (4 fois son épaisseur, 48 à 600 px). Donc
  calculable au relâchement du trait, en tâche de fond, jamais par mouvement de curseur.
- **Brevets** : PatchMatch (recherche aléatoire, Adobe, US 8 285 055, déposé en février 2009)
  serait en vigueur jusque vers 2029. Le prototype s'en passe : recherche exhaustive à
  l'échelle la plus grossière, puis locale et par cohérence avec les voisins (Ashikhmin 2001).
  L'inpainting par exemplaires de Criminisi (Microsoft, déposé en 2003) aurait expiré vers
  2023. Statuts à vérifier auprès de l'office avant de livrer.
- **Limite** : les scènes de synthèse sont favorables (textures identiques partout). Sur de
  vraies photos, attendre des répétitions et des lignes tordues quand le trou grandit ou
  couvre une structure unique ; c'est là qu'un modèle (LaMa, Apache 2.0) prendrait le relais.
- **Essai sur trois photos de Michaël (10/11/2026, 1280 px)**, zones peintes à la main.
  Bateau bleu sur l'eau avec son reflet : propre (71 ms). Poteaux électriques et sept câbles
  sur ciel bleu : ciel propre, pied du poteau plausible devant clôture et arbres, mais barbelé
  interrompu et un fragment de piquet dans le ciel (135 ms). Escargot sur gravier vert en
  perspective : l'escargot disparaît mais la zone se voit, gravier de la mauvaise taille (pris
  plus près de l'objectif) et plage plus sombre à bord net (109 ms).
- **Leçons des vraies photos** : (1) le masque doit couvrir tout l'objet, chaque oubli (cou de
  l'escargot, câble décalé de quelques pixels) est recopié dans le remplissage comme du fond ;
  prévoir de dilater la zone peinte et de pouvoir repasser sur un reste à peu de frais.
  (2) La perspective est la première vraie limite : une texture dont l'échelle varie n'a pas de
  patch de la bonne taille au bon endroit ; réduire la zone de recherche n'y change rien.
  (3) Les zones fines (câbles, poteaux) sont le meilleur cas, même sur fond détaillé.
- **Retour de Michaël (10/11/2026)** : « assez propre même si pas parfait » ; très bien sur
  le ciel, dommage que la texture des arbres ne soit pas reprise là où un poteau passait
  devant un arbre ; on ne fera sans doute pas beaucoup mieux pour le moment. Vérifié : à ces
  endroits le remplissage pose une bande de ciel uni. Piste essayée sans succès : ajouter des
  caractéristiques de texture à la comparaison des patchs (gradient absolu moyen, Newson et
  al. 2017, option `--texture`) ; à poids 50 la bande reste, à 200 de l'herbe et un arbre
  entier arrivent dans le ciel. Prolonger une structure unique (branches, toit) dépasse les
  patchs : ce sera le rôle d'un modèle. L'option reste dans le prototype, désactivée.
- **Conclusion : faisable sans modèle pour une première version**, sur la base du remplissage
  par patchs, bonne pour les objets fins ou petits et les fonds réguliers ; les gros objets
  sur texture en perspective resteront visibles tant qu'il n'y a pas de recherche à plusieurs
  échelles ou de modèle.

### Phase 2 — MVP (une appli utilisable au quotidien)

Bibliothèque

- [ ] Vue unifiée Photos + dossiers, barre latérale (albums, dossiers, favoris, récents).
      Gestion des albums de Photos, fait le 6/11/2026 à la demande de Michaël : créer un album
      ou un dossier d'albums (menu contextuel de la ligne Albums pour la racine, d'un dossier
      pour y créer dedans, et File › New Album… / New Album Folder…), supprimer un album après
      confirmation, glisser des vignettes sur un album de la barre latérale, Add to Album
      (arborescence, avec New Album… en tête pour créer depuis la sélection), Add to “<dernier
      album>” (⌃⌘A, comme Photos ; retenu dans les préférences) et Remove from Album, dans le
      menu contextuel des vignettes et dans le menu Image (sélection de la mosaïque ou photo
      ouverte dans l'éditeur, par la valeur de focus `albumsCommand` ; le retrait depuis
      l'éditeur, d'abord écarté, est venu le 17/11/2026, voir plus bas).
      - Architecture : protocole `PhotosAlbumLibrary` (identifiants seulement),
        `PhotoKitAlbumLibrary` pour PhotoKit (`canPerform` vérifié avant chaque demande, sinon
        la demande de changement est nil et ne fait rien en silence), `PhotosAlbumEditor` par
        dessus, tenu par le catalogue : c'est lui qui rend tout annulable.
      - Annulation : un album recréé par une annulation reçoit un nouvel identifiant de Photos.
        L'éditeur garde la correspondance ancien → nouveau, pour que les étapes antérieures de
        la pile (et le dernier album) le retrouvent, et enchaîne les changements un par un : un
        rétablissement dépend de ce que l'annulation d'avant a produit, et l'annulation est
        enregistrée avant que son travail ait tourné (`PendingStep`). Un album supprimé revient
        avec son titre, son dossier et ses photos ; des photos retirées reviennent en fin
        d'album (leur place dans l'ordre manuel de Photos n'est pas rendue) ; un dossier créé
        n'est défait que s'il est encore vide (Photos supprime un dossier avec son contenu).
      - Mesure par sonde (fenêtre hors écran, 40 vignettes, menu de 800 entrées) : SwiftUI
        exécute la closure d'un menu contextuel pour chaque vignette à chaque mise à jour de la
        mosaïque (280 fois en 7 mises à jour), mais n'évalue le `body` d'une vue placée dedans
        qu'à l'ouverture du menu (0 fois). L'arborescence des albums est donc une vue à part
        (`AlbumMenuItems`). Dans la barre de menus, elle est `Equatable` avec une cible stable
        à la place d'une closure, pour ne pas être reconstruite à chaque changement de
        sélection ; ce second point n'est pas mesuré.
      - Bogue vu par Michaël le 6/11/2026 : le sous-menu Add to Album se refermait tout seul au
        bout de 2 à 3 s, le menu contextuel restant ouvert. Cause, établie par sonde (menu ouvert
        par `menu(for:)` puis `popUpContextMenu`, identités des `NSMenuItem` relevées toutes les
        100 ms ; lancer la sonde depuis un timer du run loop, pas depuis la main queue, sinon les
        mises à jour SwiftUI ne passent pas pendant le suivi du menu) : à chaque mise à jour de la
        vue qui porte `.contextMenu`, SwiftUI remplace tous les éléments de premier niveau du menu
        ouvert (le sous-menu, lui, est réutilisé), ce qui ferme le sous-menu déployé. Or la
        photothèque de Michaël changeait toutes les 1 à 2 s ce jour-là (analyse ou synchro de
        Photos, 4 506 photos modifiées depuis le lancement précédent) et chaque changement
        reconstruit la mosaïque. Avec un contenu stable, il reste un unique remplacement, à la
        première mise à jour de la fenêtre après l'ouverture du menu. Correction : chaque vignette
        est une `AssetGridCell` `Equatable` (photo, index, sélection, état du menu, identités de
        la source et d'un objet `AssetGridActions` qui porte les closures), donc les mises à jour
        de la mosaïque ne l'atteignent pas ; et la mosaïque se met à jour elle-même à
        `NSMenu.didBeginTrackingNotification` pour consommer l'unique remplacement avant qu'un
        sous-menu soit ouvert (sonde : plus aucun remplacement ensuite). La barre de menus n'a
        pas ce défaut (sonde : éléments inchangés quand les commandes se réévaluent). Leçon
        générale : une vue qui porte un menu contextuel avec sous-menu doit avoir des entrées
        stables. Non vérifié à l'écran par moi ; à confirmer par Michaël.
      - Journal de Michaël au lancement : « Listed 787 albums in 222 folders in 266 ms »
        (Debug). La liste est relue tout de suite après une création ou une suppression (pour
        pouvoir sélectionner le nouvel album), puis une seconde fois à la notification de
        Photos : environ une demi-seconde sur l'acteur principal par création. À sortir de
        l'acteur principal si ça se sent.
      - Vérifié : 10 tests de `PhotosAlbumEditor` sur une fausse photothèque (annulation,
        rétablissement, identifiants remplacés, ordre des changements, échecs), compilation et
        lancement. Non vérifié à l'écran : tout ce qui écrit dans la vraie photothèque, le
        glisser-déposer (départ depuis la mosaïque à côté des clics de sélection, surbrillance
        et dépôt sur la ligne d'album), le dialogue de nom et la fluidité des menus avec 787
        albums.
      - Recherche d'un album par son nom, fait le 12/11/2026 à la demande de Michaël (787
        albums : l'arborescence du menu est longue à parcourir) : Add to Album › Search… en tête
        du sous-menu (menu contextuel et menu Image, ⌥⌘A) ouvre une feuille avec le champ en
        haut et les albums trouvés dessous, tous dossiers confondus, le chemin des dossiers en
        gris à droite (icônes d'album et de dossier de la barre latérale, en gris, ajoutées le
        jour même : la liste en texte seul était « un peu austère »). Le clavier reste dans le champ : flèches pour déplacer la surbrillance,
        Retour pour ajouter, clic sur une ligne pour la choisir. L'album affiché est écarté.
        - Pourquoi pas un champ dans le menu lui-même : un `Menu` SwiftUI n'accepte pas de champ
          de saisie, et le SDK 27.2 n'ajoute rien à `NSMenu` pour ça. Il faudrait reconstruire le
          menu contextuel en AppKit (`NSMenuItem.view`) et y perdre ce qui a été réglé le 6/11.
        - Règle de recherche, celle de `SearchText` (sans casse ni accents, par morceau de mot) :
          chaque mot tapé doit se trouver dans le titre de l'album ou dans le nom d'un de ses
          dossiers. Ordre : titre qui commence par la saisie, puis mots en début de mot, puis
          n'importe où dans le titre, puis trouvé grâce à un dossier ; par titre à rang égal.
        - Architecture : `PhotosAlbumSearch` (index plié et trié une fois, interrogé à chaque
          frappe) et `PhotosAlbumPickerModel` (saisie, résultats, surbrillance) dans LibraryKit,
          `AlbumSearchView` dans l'app. La liste est dessinée à la main (`LazyVStack`) : une
          `List` prendrait le focus pour montrer sa sélection.
        - Le champ est le champ de recherche du système (`SearchField`, un `NSSearchField` :
          SwiftUI ne le propose que par `.searchable`, lié à une barre d'outils). Le premier jet,
          un `TextField` nu dans un rectangle gris, était une imitation : pas de bouton d'effacement
          et une couleur à moi, ce que Michaël a relevé. Flèches et Retour passent par le délégué
          (`doCommandBy`) ; Échap efface d'abord la saisie, puis ferme, comme partout dans macOS.
        - Bogue vu par Michaël le 13/11/2026 sur sa bibliothèque : des titres tronqués à côté
          d'un vide. Cause : `frame(maxWidth:)` sur le chemin des dossiers prend toute la largeur
          permise même quand le chemin est court (mes données de sonde n'avaient que des chemins
          longs). Remplacé par un `Layout` (`TitleAndDetailLayout`) : le chemin reçoit ce qu'il
          demande jusqu'à un plafond, le titre le reste, et ce que le titre laisse revient au
          chemin. Leçon : sonder avec des données de la forme de celles de Michaël (titres longs,
          chemins courts « 2010 › 05 - Mai »).
        - Relu les pages Sheets, Lists and tables et Buttons des guidelines le 13/11/2026 :
          conforme pour la feuille (tâche courte, Cancel et un seul bouton mis en avant, verbe),
          l'ellipse au milieu des titres et l'icône en tête de ligne. Écart connu : la liste
          est dessinée à la main (couleurs de sélection du système reprises).
        - Feuille redimensionnable (la page Sheets le conseille quand le contenu y gagne), sa
          taille retenue dans les préférences. Sonde : un cadre flexible ne suffit pas (la feuille
          garde 470 pt de large et n'est pas redimensionnable) ; il faut en plus
          `.presentationSizing(.fitted)`, et la taille idéale devient la taille d'ouverture
          (bornes 380 × 280 à 900 × 1000 reprises par la fenêtre de la feuille). Non vérifié à
          l'écran : le redimensionnement à la souris.
        - Question de Michaël : réutiliser le champ de recherche du menu Aide ? Non : AppKit ne
          l'installe que dans le menu Aide (`NSApplication.helpMenu`). On peut seulement y ajouter
          des résultats (`NSUserInterfaceItemSearching`). En revanche il cherche déjà dans tous
          les éléments de la barre de menus, donc en principe dans les albums du menu Image ; non
          essayé.
        - Mesure (Debug, 888 albums dans 222 dossiers) : index construit en 9 ms, une frappe
          1 à 2 ms.
        - Vérifié : 10 tests, et par sonde dans une vraie feuille hors écran : le focus arrive
          dans le champ, les flèches déplacent la surbrillance, Retour ajoute une seule fois (par
          le champ comme par le bouton par défaut), Échap efface puis ferme, captures claires et
          sombres avec titres et dossiers longs. Non vérifié à
          l'écran : l'élément Search… dans les deux menus et son raccourci.
      - Albums d'une photo dans le panneau Info, fait le 17/11/2026 à la demande de Michaël :
        section Albums sous Info (grille, carte et onglet Info de l'éditeur), le titre de chaque
        album au-dessus du chemin de ses dossiers ; à plusieurs photos, « Albums in Common »,
        les albums qu'elles ont toutes, comme pour les mots-clés. Un clic sur la ligne ouvre
        l'album par la sélection de la barre latérale ; l'album affiché n'est pas cliquable.
        Depuis l'éditeur, les modifications non enregistrées sont d'abord demandées (même
        dialogue que pour passer à une autre photo).
        - Architecture : `LibrarySource.hasAlbums(for:)` et `albumIDs(containing:)` (identifiants
          seulement, vides par défaut ; Photos interroge
          `PHAssetCollection.fetchAssetCollectionsContaining` hors acteur principal ; la carte
          relaie au membre qui détient la photo), `AssetAlbumsModel` dans LibraryKit
          (intersection des albums de la sélection), `AssetAlbumsSection` dans l'app, qui nomme
          les albums d'après `PhotosAlbumList.tree` : ceux que la barre latérale ne liste pas
          (partagés, synchronisés, Favoris) sont écartés, puisqu'on ne peut pas les ouvrir. La
          fenêtre donne le chemin par la valeur d'environnement `albumNavigation`.
        - Rafraîchissement : ajouter une photo à un album ne change pas la photo, et Photos
          signale des changements toutes les secondes ou deux pendant ses analyses : relire à
          chaque notification coûterait trop. `PhotosAlbumList.contentVersion` est donc
          incrémenté quand Qaama ajoute ou retire lui-même (annulations comprises) et quand la
          liste des albums est relue ; la section relit alors la sélection. Hypothèse non
          vérifiée : qu'un ajout fait dans Photos même fasse relire la liste (Photos signale-t-il
          l'album comme changé ?) ; sinon le panneau ne suit ce changement-là qu'à la sélection
          suivante.
        - Leçon : `.buttonStyle(.link)` reste d'un bleu fixe, quelle que soit la teinte (vu dans
          la sonde, teinte grise appliquée). Pour une liste, ligne entière cliquable en style
          `.plain` avec une flèche grise au bout, comme le bouton ellipse de la ligne File. Le
          lien bleu de la date (Captured) est resté tel quel.
        - Mesure : aucune sur une vraie photothèque. Le modèle journalise « Read the albums of
          N photos in X ms » (catégorie `AssetAlbumsModel`) : à relever par Michaël avec ses
          787 albums, pour une photo et pour 50.
        - Vérifié : 6 tests d'`AssetAlbumsModel`, un de la carte, un de `PhotosAlbumEditor`
          (version incrémentée, annulation comprise), un du parcours de la hiérarchie ; sonde
          hors écran en clair et en sombre (une photo, plusieurs, aucune, titres et dossiers
          longs tronqués dans la colonne de 280). Non vérifié à l'écran : le clic lui-même (un
          bouton SwiftUI ne reçoit pas les clics simulés de la sonde), la vraie requête PhotoKit
          et l'ouverture depuis l'éditeur.
        - Reste possible : sélectionner la photo dans l'album ouvert et y faire défiler la
          grille ; déplier le dossier de l'album dans la barre latérale.
      - Retour depuis un album ouvert par le panneau Info, fait le 17/11/2026 à la demande de
        Michaël : bouton Back de la barre d'outils (le chevron de l'éditeur) et View › Back
        (⌘[), qui ramènent là où l'on était : grille au même endroit, même sélection, même photo
        rouverte dans l'éditeur si l'on en venait. Les albums ouverts l'un depuis l'autre se
        remontent un par un ; un clic dans la barre latérale fait oublier le chemin.
        - Constat (sonde minimale) : un `ScrollView` retiré puis remis à l'écran repart à
          l'offset 0. La grille repartait donc en haut à chaque retour de l'éditeur ; le même
          mécanisme la remet maintenant en place là aussi (autour de la photo affichée en
          dernier si l'on a changé de photo dans l'éditeur).
        - Architecture : `VisitTrail` (LibraryKit, générique, testé) tenu par la fenêtre, avec
          pour chaque visite un `LibraryPlace` (sélection, place de la grille, photo en cours
          d'édition) ; `LibraryVisits` dans l'environnement donne à `LibraryContentView` de quoi
          partir et revenir, et `LibraryArrival` lui remet la place une seule fois. La place de
          la grille est un `GridPlace` : la première vignette entièrement visible et sa distance
          au haut de la zone visible, lue dans les cadres du `GridViewport` et rendue par
          `scrollTo(id:anchor:)` ; `GridPlaceKeeper` la garde d'une grille à la suivante.
        - Leçon : à l'apparition d'une bibliothèque, la fenêtre place ses colonnes en plusieurs
          passes (zone visible de 100 × 100, puis 24 de large, puis la vraie taille) ; un
          `scrollTo` fait dans une taille provisoire est perdu. La place est donc réalignée à
          chaque changement de taille pendant une seconde (`GridViewport.arrive(at:)`).
        - Mesure (sonde, vraie grille, 400 photos d'exemple) : après un aller-retour, la même
          vignette au même endroit à 0,2 pt près (153,3 puis 153,1 ; 53,8 puis 53,6). L'offset
          brut diffère (3137 puis 3188) : les hauteurs estimées de `LazyVGrid` ne sont pas
          celles d'avant, d'où le repérage par vignette et non par offset.
        - Vérifié : 4 tests de `VisitTrail` ; sonde de `LibraryContentView` à l'arrivée d'un
          retour (bouton Back avec son aide, sélection, grille à la place demandée, éditeur
          rouvert). Non vérifié à l'écran : le parcours complet dans l'app (clic sur l'album,
          Back, View › Back), et le retour de l'éditeur sur la photothèque de 74 000 photos.
      - Déplacer un album ou un dossier par glisser-déposer dans la barre latérale, fait le
        2/12/2026 à la demande de Michaël : « avec un glissé déposé dans la barre latérale, on
        peut déplacer vers le haut ou vers le bas un album et on peut le placer dans un
        sous-dossier ou dans un dossier parent ». Entre deux lignes d'un niveau d'albums : il va
        là (la liste trace la ligne d'insertion du système) ; sur la ligne d'un dossier : il y va,
        en dernier ; sur la ligne Albums : à la racine, en dernier. Les dossiers se déplacent
        aussi, avec leur contenu (jamais dans eux-mêmes ni dans un de leurs sous-dossiers).
        Annulable (« Move Album », « Move Folder ») : retour entre les mêmes voisins.
        - Ordre : la barre latérale triait par titre, dossiers d'abord. Réordonner n'a de sens
          qu'avec l'ordre que Photos garde : elle montre maintenant cet ordre (lecture sans
          tri), ainsi que les menus Add to Album. Non vérifié sur la photothèque de Michaël :
          que cet ordre soit bien celui que Photos affiche (787 albums).
        - Architecture : `PhotosAlbumLibrary.move(_:to:)` avec une place nommée par son voisin
          suivant (`PhotosAlbumPlace`) plutôt que par un index, que des albums non listés
          (partagés) décaleraient ; il rend la place d'avant, qui sert à l'annulation.
          `PhotosAlbumMove.dropping` (pur, testé) traduit un dépôt de la barre latérale (dossier,
          index ou ligne du dossier) en déplacement, ou en rien quand l'album ne bougerait pas.
          PhotoKit : `moveChildCollections(at:to:)` dans un même dossier, sinon retrait de
          l'ancien et insertion dans le nouveau dans le même bloc de changement ; la racine par
          `PHCollectionListChangeRequest(forTopLevelCollectionListUserCollections:)`. Le dossier
          racine de la photothèque (sous-type `.rootFolder`, macOS 27) ne compte plus comme le
          dossier d'un album, dans `albumContent` aussi.
        - Glisser-déposer, établi par sonde (une `List` de barre latérale hors écran, des
          `NSDraggingInfo` factices passés au `draggingUpdated`/`performDragOperation` de la
          `NSOutlineView` de SwiftUI, à chaque hauteur de ligne) : un dépôt entre deux lignes va
          au `ForEach.dropDestination` du niveau avec le bon index ; un dépôt sur une ligne au
          `dropDestination` de la ligne ; sur un album (qui ne prend que des photos), SwiftUI
          le change de lui-même en « après cet album ». Deux pièges : SwiftUI plante (« index -1
          out of bounds ») au dépôt en tête d'un dossier ouvert et vide, d'où un dossier vide
          dessiné en simple ligne, sans triangle ; et `.badge` (ou un autre modificateur de
          ligne) posé par-dessus `.draggable` fait que la liste ne donne rien à glisser, d'où
          `.draggable` en dernier sur la ligne (`AlbumDragSource`). Le type glissé
          (`AlbumDrag`, `fr.michaelperrin.qaama.album`) reste dans le processus : le Finder
          n'en fait pas de fichier.
        - Vérifié : 11 tests (`PhotosAlbumMoveTests`, déplacements et annulations de
          `PhotosAlbumEditor` sur la fausse photothèque, qui garde maintenant un ordre), sondes,
          compilation. Non vérifié à l'écran : le geste lui-même, la ligne d'insertion et la
          surbrillance, et surtout l'écriture dans la vraie photothèque (sortir un album d'un
          dossier vers la racine, le retrait et l'insertion dans un même bloc). Le journal
          (catégorie `PhotoKitAlbumLibrary`) dit où chaque déplacement a mis l'album.
        - Retour de Michaël le 2/12/2026 : « Ca marche pour la réorganisation au sein du même
          dossier. Par contre, je n'ai pas pu mettre dans un sous-dossier » (alerte « Photos
          doesn't allow this change to “Albums” »). Cause : le dossier racine de la photothèque
          répond non à `canPerform(.removeContent)`, alors que la requête de la racine est
          documentée pour ajouter, retirer et réordonner. Correction : le déplacement vers un
          autre dossier ne fait plus que l'insertion (un album n'a qu'un parent : il quitte
          l'ancien) ; le retrait explicite, en plus, aurait pu laisser l'album sans parent si
          Photos l'appliquait après l'insertion. La racine n'est plus interrogée par
          `canPerform` ; une requête refusée (nil) et un album resté en place après coup sont
          signalés comme échecs. À revérifier par Michaël : racine → dossier, dossier → racine,
          dossier → autre dossier, et l'annulation de chacun. Revérifié par Michaël : « Ca fonctionne très bien ! »
        - Ouverture au survol, demandée par Michaël le 2/12/2026 : « quand on glisse dépose et que
          l'on hover sur un dossier, il faudrait que ce dossier s'ouvre pour facilement déposer
          dans des sous-dossiers ». Sonde : ni la `NSOutlineView` de SwiftUI ni
          `springLoadingBehavior(.enabled)` sur le `DisclosureGroup` n'ouvrent un dossier fermé
          survolé. Fait dans la barre latérale : `isTargeted` du dépôt sur la ligne du dossier
          lance une attente, puis le dossier entre dans `expanded` (il reste ouvert, comme les
          autres). Délai : le réglage du système (Accessibilité › Contrôle du pointeur), lu dans
          les préférences globales `com.apple.springing.enabled` et `.delay` faute d'API ; clés
          non documentées, repli sur 0,5 s. Seulement pour un album glissé : les photos glissées
          depuis la grille n'ouvrent pas les dossiers, qui ne les acceptent pas. Vérifié par
          Michaël : « Ça fonctionne très bien. »
        - Ouverture au survol pour les photos glissées depuis la grille : demandée par Michaël
          le 2/12/2026, puis abandonnée à son choix (« Option 3 ») après les sondes. Un dossier
          ne sait qu'une photo le survole que s'il déclare la recevoir : avec un refus
          (`.forbidden`, `.cancel`), SwiftUI annonce l'entrée et la sortie dans la même mise à
          jour ; seule une proposition qui accepte (`.move`, `.copy`) garde l'entrée. Et une
          ligne n'a qu'un dépôt actif, le plus extérieur : un `onDrop` ajouté par-dessus le
          `dropDestination` des albums lui prenait les albums. Il aurait fallu un `DropDelegate`
          unique par dossier et, soit accepter les photos pour les refuser au lâcher
          (bricolage : le curseur ment), soit donner un sens au dépôt de photos sur un dossier
          (un nouvel album dedans). Pour un album rangé loin : Add to Album › Search… (⌥⌘A).
      - Renommer un album ou un dossier d'albums, fait le 16/12/2026. Demande de Michaël :
        « Implémenter le renommage d'un album ou d'un dossier (à voir si on fait une modale ou de
        l'inline) pour Apple Photos. A voir si on implémente le renommage de dossier pour les
        photos locales. » Retenu : dans la ligne, comme Photos et le Finder dans leur barre
        latérale et comme les masques (que Michaël avait voulus « inline plutôt que dans une
        modale »), par `InlineNameField` ; Rename Album / Rename Folder au menu contextuel, sans
        points de suspension (aucune question de plus). `PhotosAlbumLibrary.rename` (titre de la
        demande de changement PhotoKit, après `canPerform(.rename)`), étape annulable de
        `PhotosAlbumEditor` qui suit les identifiants recréés par une annulation. Un nom vide ou
        inchangé ne fait rien. Pas de double-clic : dans la barre latérale il n'est pas d'usage,
        et la ligne sert déjà au glisser.
        Sous-dossiers sur disque faits aussi : `FolderLibrarySource.renameFolder(at:to:)` renomme
        le répertoire (les sidecars suivent) et réécrit les chemins du catalogue
        (`CatalogStore.relocateDirectory`) : mêmes identifiants, donc décisions, retouches et
        aperçus suivent. `FolderRename`, publié par la source à chaque renommage (annulations
        comprises), fait suivre la sélection et les lignes ouvertes de la barre latérale. Pas le
        dossier ajouté lui-même : le bac à sable n'ouvre pas son parent, et le signet le perdrait.
        Ne suivent pas encore : un filtre enregistré sur ce sous-dossier, l'historique
        Précédent/Suivant.
        Deux leçons à l'essai de Michaël. Plantage reproduit deux fois sur Rename Folder d'un
        dossier d'albums (un album, sans enfants, passait) : le champ, plus haut que le nom, et le
        glisser retiré pendant l'édition changeaient la ligne ; SwiftUI la rechargeait dans
        l'`NSOutlineView` pendant une mise en page (`reloadItem:reloadChildren:`), qui levait une
        exception (`NSLayoutConstraint setActive:`). Le champ se pose désormais par-dessus le nom
        (masqué), la ligne garde sa taille et ses vues. Puis le focus : « au bout d'un moment en
        mode renommage c'est impossible d'avoir le focus dans la case d'édition […] dès qu'on
        clique sur la case, ça sort du mode édition ». Le champ apparaissait pendant la fermeture
        du menu contextuel, la liste reprenait le clavier, et une ligne de liste ne laisse pas un
        champ le prendre au clic. `InlineNameField` redemande le clavier jusqu'à l'avoir, et une
        perte dans la première demi-seconde le fait redemander au lieu de terminer. Vérifié par
        Michaël : « Ça marche ».
      - Supprimer un dossier d'albums, fait le 16/12/2026 (Michaël : « Implémenter la
        suppression d'un dossier d'album »). Comme Photos, le dossier part avec tout ce qu'il
        contient ; Delete Folder… au menu contextuel, confirmation qui dit combien d'albums
        partent. Une seule demande PhotoKit, qui nomme chaque album et sous-dossier (ce que
        Photos fait des albums d'un dossier supprimé seul n'est pas documenté ; un album resté
        reviendrait en double à l'annulation). Annulation : l'arbre entier recréé en un seul
        bloc de changements (une demande de création prend les substituts de son contenu),
        albums avec leurs photos, puis remis devant son ancien voisin ; chaque ancien
        identifiant renvoie au nouveau (`replacements`), si bien que les étapes plus anciennes
        et le dernier album suivent. Un album intelligent fait dans Photos ne se recrée pas par
        PhotoKit (il reviendrait en album ordinaire) : un dossier qui en tient un est refusé
        (`cannotRestore`), à supprimer dans Photos. Vérifié par Michaël : « Ça marche ».
      - Reste : glisser sur
        Favoris, faire suivre le jumeau JPEG d'un RAW ajouté à un album, filtrer les albums de
        la barre latérale par leur nom. (Raccourci pour Remove from Album : ⌫, le 17/11/2026.)
- [x] Supprimer, dupliquer, retirer de l'album depuis l'éditeur, fait le 17/11/2026 à la demande
      de Michaël. Image › Duplicate Photo (⌘D) et Delete Photo (« Delete 3 Photos » selon la
      sélection), dans le menu contextuel des vignettes et dans celui de la photo ouverte (clic
      secondaire sur le canevas, où figure aussi Remove from Album). Dans l'éditeur, la photo
      supprimée ou retirée de l'album laisse la place à la suivante (sinon la précédente, sinon
      retour à la mosaïque) ; le retrait demande d'abord quoi faire des retouches non
      enregistrées (`UnsavedChangesPrompt`, partagé avec les flèches), la suppression non.
      - Menu : Image plutôt que File, comme Photos : c'est le menu de ce qu'on fait aux photos
        sélectionnées, à côté des albums ; File garde ce qui crée ou sort des fichiers. Pas de
        points de suspension : une confirmation ne demande aucune information de plus (HIG).
      - Touche ⌫, convention de Photos : supprime, sauf dans un album où elle retire de l'album
        (annulable, sans question) et où supprimer devient ⌘⌫. À valider par Michaël, qui avait
        demandé ⌫ pour supprimer.
      - Confirmation : dans un dossier, alerte de l'appli (« Delete » par défaut, sans style
        destructif puisque l'action est choisie exprès, HIG). Pour Photos, la question du
        système ne peut être ni évitée ni reformulée : l'appli n'en ajoute pas une seconde
        (constaté par Michaël le 17/11 : « Allow “Qaama” to delete this photo? », avec la
        mention de Recently Deleted pour 30 jours ; une alerte par lot, pas par photo. Pas de
        contournement par AppleScript : la commande `delete` de Photos ne prend que des albums
        et des dossiers). Le
        HIG déconseille l'alerte pour une suppression annulable (cas des dossiers) : gardée à
        la demande de Michaël, à revoir à l'usage.
      - Dossiers : le fichier et son sidecar vont à la corbeille (`FileTrash`, un dossier dans
        les tests) et l'annulation les en ressort. Sonde du 17/11 : une appli sandboxée peut
        déplacer hors de la corbeille le fichier qu'elle vient d'y mettre (essai dans le
        conteneur d'une appli de test ; à confirmer sur un dossier ouvert par signet et sur un
        volume externe). La photo revient sous le même identifiant : le catalogue retrouve son
        fichier (identifiant système) et son sidecar. La liste suit tout de suite
        (`CatalogStore.markMissing`), sans attendre le prochain listage du dossier.
      - Copie d'un dossier : nom du Finder (« IMG_1 copy.jpg », puis « copy 2 »), sidecar
        recopié sous un nouvel identifiant. Bogue trouvé par les tests : l'indexeur rattachait
        la copie à l'élément de l'original par l'empreinte (« IMG_1 copy.jpg » est listé avant
        « IMG_1.jpg »), et l'original devenait une nouvelle photo. L'empreinte ne vaut plus que
        pour un élément dont le fichier a disparu ; cela vaut aussi pour une copie faite dans
        le Finder.
      - Photos : `PHAssetChangeRequest.deleteAssets` (corbeille de Photos, 30 jours). PhotoKit
        ne sait pas en ressortir une photo : la suppression n'est pas annulable, seule
        exception à la règle. La copie est une nouvelle photo créée depuis les ressources de
        l'original (`PHAssetCreationRequest`), avec la version retouchée et les données
        d'ajustement quand il y en a (`supportsAssetResourceTypes` répond oui pour photo +
        fullSizePhoto + adjustmentData, sondé le 17/11) ; date, lieu, favori, note et mots-clés
        sont recopiés, et la copie rejoint l'album affiché. Annuler la copie la supprime, avec
        la question du système.
      - Rubrique « Recently Deleted » avec restauration, demandée par Michaël le 22/11/2026
        (« au moins pour Apple Photos ») : pas faite. Constaté dans le SDK 27.2 : aucune API
        publique ne liste les photos supprimées ni n'en ressort une. Ce qui existe : en privé,
        `PHFetchOptions.includeTrashedAssets` et `PHAssetChangeRequest.undeleteAssets:` (noms
        vus à l'exécution, non essayés ; refus du Mac App Store, fragile) ; en AppleScript,
        `recently deleted album` en lecture seule, sans commande de restauration. Autre voie
        propre proposée : une corbeille propre à Qaama (la photo masquée dans l'appli, la vraie
        suppression PhotoKit au vidage ou après 30 jours), qui rendrait aussi la suppression
        annulable. Arbitrage de Michaël : « Mince dommage en effet. Je pense que pour le moment
        on ne va rien implémenter alors. » Puis : « C'est vrai que la corbeille Qaama n'est pas
        bête à y réfléchir quand même. » Piste gardée ouverte, à reprendre aussi si Apple
        ouvre l'API.
      - Corbeille propre à Qaama, faite le 22/11/2026 sur décision de Michaël : « Allez, on
        implémente la corbeille Qaama. J'aime bien l'idée du ⌘Z car c'est embêtant que ça ne
        soit pas possible à l'heure actuelle. »
        - Supprimer une photo de Photos ne la supprime plus dans Photos : son identifiant est
          noté dans `PhotosTrash` (JSON dans Application Support, donnée de l'utilisateur comme
          les préréglages de filtres), sans question, et ⌘Z la ramène. La suppression dans
          Photos n'est donc plus une exception à « tout est annulable ».
        - Toutes les sources Photos (photothèque, albums, carte, préréglages, imports) écartent
          ces photos par le prédicat (`NOT (localIdentifier IN …)`, réunie à la liste des
          jumeaux JPEG : PhotoKit ne reçoit toujours qu'une liste). Elles suivent la corbeille
          par son numéro de version et relistent en gardant les mois en place, comme pour un
          changement de la photothèque : la grille ne bouge pas.
        - « Recently Deleted » dans la barre latérale, sous Apple Photos, tant qu'elle contient
          des photos : une `PhotosLibrarySource` qui ne liste qu'elles (`listsTrash`), sans
          éditeur, ni carte, ni albums. Restore Photo (annulable, nouvelle capacité
          `.restoration`) ; Delete Photo y supprime pour de bon dans Photos, avec la question
          du système et les 30 jours du Recently Deleted de Photos, sans annulation.
        - Pas de vidage automatique après 30 jours : PhotoKit poserait sa question à
          l'improviste, au lancement. Les photos restent jusqu'à restauration ou suppression.
        - Une photo sortie de la photothèque par ailleurs (supprimée dans Photos) est oubliée
          de la corbeille quand Recently Deleted se charge ou que la photothèque perd des
          photos ; jamais avec un accès limité, où PhotoKit peut taire une photo qui existe.
        - Paire RAW + JPEG : supprimée d'un bloc, elle s'affiche et se restaure d'un bloc ; un
          jumeau supprimé seul (jumeaux affichés) reste une photo à part dans la corbeille.
        - Limites connues : la photo reste visible dans Photos.app et sur les autres appareils
          tant qu'elle n'est pas supprimée depuis Recently Deleted ; les compteurs d'albums de
          la barre latérale (estimations de Photos) la comptent encore ; annuler une copie ou
          un import supprime toujours directement dans Photos, avec la question du système ;
          les dossiers gardent la Corbeille du Finder ; pas de bouton « tout restaurer » (⌘A puis
          la commande). « Delete All » ajouté le 22/11 dans le bandeau, à la demande de Michaël
          (« Le bouton "Tout supprimer" pourrait être utile ») : supprime ce que la rubrique
          liste, filtres compris, avec la question du système.
        - Non vérifié à l'écran : rien n'a été lancé par l'agent. À essayer par Michaël :
          supprimer, ⌘Z, l'entrée de la barre latérale et son compteur, Restore, la suppression
          définitive, et la tenue de la grille de 74 000 photos au moment où une photo part
          (un nouveau listage par source Photos chargée, 60 à 80 ms chacun d'après les mesures
          du prédicat `NOT IN`).
      - Paire RAW + JPEG affichée comme une seule photo : supprimée et copiée d'un bloc, sinon
        le JPEG resterait et apparaîtrait comme une photo à part.
      - Convertir un RAW en JPEG, fait le 23/12/2026 à la demande de Michaël : « Le but serait de
        ne pas garder le RAW quand il n'était finalement pas très utile ». Image › Convert to
        JPEG et menu contextuel, dans la grille seulement (pas dans l'éditeur).
        - Arbitrages de Michaël, sur options proposées : pour une paire RAW + JPEG, « selon les
          retouches » (sans retouche, le JPEG du boîtier reste tel quel ; retouchée, le JPEG
          rendu le remplace) ; pour Photos, le RAW va dans le Recently Deleted de Qaama plutôt
          que d'être supprimé dans Photos, ce qui garde ⌘Z sans question du système.
        - JPEG pleine taille à la qualité par défaut de l'export (0,92), sans les crédits de
          l'export. Instantanés et historique ne suivent pas : ils décrivent le RAW.
        - Tout est rendu avant de toucher à la bibliothèque : Stop ne change rien. Dans un
          dossier, l'échange avec la corbeille se fait en entier ou pas du tout, par photo ;
          corbeille vidée entre-temps, l'annulation échoue et le JPEG reste.
        - Leçon : l'index de Photos apparie par nom et seconde de prise de vue, si bien que le
          JPEG converti passait pour le jumeau du RAW et aurait été masqué. Un jumeau n'est plus
          masqué que si son RAW est listé, ce qui corrige aussi le RAW supprimé seul.
        - « Keep Only JPEG » et « Keep Only RAW » pour les paires, le 23/12/2026, sur une idée de
          Michaël (« Faudrait-il appeler l'entrée de menu "Keep only JPEG" et "Keep only RAW" si
          c'est une paire JPEG + RAW ? »), dans le menu contextuel et le menu Image. Le menu
          contextuel ne montre que ce qui convient ; le menu Image garde les trois commandes,
          grisées sinon. Sélection mixte : Convert to JPEG. Une paire tenue par Photos en une
          seule photo et retouchée ne garde pas son seul RAW : la retouche porte sur le JPEG.
        - Non vérifié en conditions réelles : la conversion dans Photos (rien n'a été écrit dans
          la photothèque de Michaël) et un vrai RAW (les tests en utilisent un factice).
      - `UndoableSteps` : la file de changements annulables d'`PhotosAlbumEditor`, extraite pour
        servir aussi aux fichiers des dossiers et aux copies de Photos. Leçon : la fermeture
        qu'elle garde doit être typée `@MainActor`, sinon une fermeture synchrone isolée
        s'exécute hors de l'acteur principal et l'exécution s'arrête sur l'assertion
        d'isolation.
      - Clic secondaire sur une photo hors sélection (remarque de Michaël le 17/11) : le menu
        agissait bien sur la photo cliquée, mais l'anneau de sélection et le panneau Info
        restaient sur l'autre. La photo cliquée est maintenant sélectionnée à l'ouverture du
        menu, comme dans Photos ; sur une photo déjà sélectionnée, la sélection reste. SwiftUI
        n'a pas de « ce menu contextuel s'ouvre » : c'est le `body` d'une vue placée dans le
        menu qui le dit (`ContextMenuOpening`), rapproché du début de suivi d'un menu
        (`NSMenu.didBeginTrackingNotification`). Mesuré par sonde (vraie mosaïque hors écran,
        `menu(for:)` puis notifications de suivi) : ce `body` n'est évalué qu'à la
        construction du menu, jamais lors des mises à jour de la mosaïque, y compris pour un
        menu déjà ouvert une fois ; il ne l'est pas si la vue n'ajoute aucun élément au menu
        (`EmptyView`) ; et il ne l'est qu'une fois tant que le contenu du menu ne change pas,
        d'où un compteur donné à toutes les vignettes à chaque fermeture de menu
        (`menuGeneration`). Six cas vérifiés : première et deuxième ouverture sur la même
        photo, clic sur une photo de la sélection, sur une troisième, changement de la
        photothèque puis ouverture d'un autre menu, autre menu juste après une fermeture.
        Non vérifié avec un vrai clic à l'écran.
      - Non vérifié en conditions réelles (rien n'a été lancé ni supprimé dans la photothèque
        de Michaël par l'agent ; la suppression dans Photos a été essayée par Michaël) : la
        copie dans Photos, la copie d'une photo retouchée
        (la retouche est-elle bien rouverte par Qaama ?), le menu contextuel sur le canevas
        Metal, la touche ⌫ selon l'endroit où est le focus. Une Live Photo est copiée sans sa
        vidéo.
- [x] Grille performante (vignettes en cache, prefetch), tri et filtres (date, type,
      RAW, édité/non édité, favoris), recherche simple.
      Fait le 30/10/2026 : tri (dates, note, nom), filtres (note, drapeau, modifié, RAW,
      favoris), recherche noms et mots-clés pour les dossiers ; Photos en natif pour dates,
      favoris, note (prédicats confirmés par sonde, PhotoKit ne documente pas la note).
      Prefetch des vignettes Photos le 30/10/2026 (fenêtre de 60 lignes autour de l'écran via
      `PHCachingImageManager`, libérée au-delà). Filtre par type de fichier fait le 3/12/2026 (plus bas).
      Panneau de filtres le 19/11/2026 (demande de Michaël, sur le principe de celui de
      Photomator) : le menu de filtres devient un popover à cases à cocher (Favorites, Edited,
      RAW, Rating, Flag, Date, Location), avec interrupteur général et remise à zéro.
      - Nouveaux filtres : note comparée dans les deux sens (au moins, au plus, exactement, et
        « Unrated »), bornes incluses, sinon « plus de 5 étoiles » ne listerait rien ; plage de
        dates en jours entiers du calendrier ; lieu avec rayon de 50 m à 1 000 km (borne basse à 1 km d'abord, abaissée le même jour à la demande de Michaël ; mètres ou pieds affichés sous 1 km ou 1 mile) (curseur
        logarithmique, champ, carte qui dessine le disque et où l'on clique le centre, recherche
        de lieu partagée avec le panneau Info : `PlaceSearchModel`).
      - Modèle : `LibraryQuery.filters` (`LibraryFilters`) ne dit que ce qui s'applique, c'est
        tout ce que lisent les sources ; ce que montre le panneau (cases, valeurs gardées case
        décochée, interrupteur) est `LibraryFilterSettings`, gardé par bibliothèque dans
        `LibraryFilterPanels`. Si la requête a été changée autrement, le panneau se relit
        depuis elle.
      - Dossiers : SQL (dates et position corrigées prises en compte, position retirée = aucun
        lieu). Pour le lieu, SQLite garde la boîte autour du disque (antiméridien et pôles
        traités) et la distance (haversine) est mesurée en Swift, SQLite n'ayant pas de
        trigonométrie garantie. Photos : dates et note en prédicat natif ; lieu par l'index
        local (positions déjà indexées pour la carte), rendu en liste d'identifiants comme la
        recherche, donc partiel tant que l'index n'est pas fini (bandeau).
      - Mesures (Debug, données synthétiques) : lieu sur 74 000 photos indexées, 7 ms pour un
        rayon de 25 ou 200 km, 32 ms pour 1 000 km (55 000 photos retenues) ; dossier de
        20 000 photos, 4 ms à 25 km, 59 ms à 200 km, le coût étant le décodage des lignes
        retenues (377 ms sans filtre). Le rayon n'est appliqué qu'au relâchement du curseur
        (ou après 300 ms de pause), le disque suit en direct.
      - Vérifié : tests des filtres, du SQL, du prédicat, de l'index et de l'état du panneau ;
        mise en page par sonde hors écran, clair et sombre. Non vérifié par moi, à confirmer
        par Michaël dans l'appli : le popover lui-même (carte MapKit dans un popover, clic sur
        la carte, champ de recherche et ses résultats au clavier, sélecteurs de date), le
        disque en couleur d'accent grise sur la carte, le filtre par lieu et par dates sur la
        vraie photothèque.
      - Écarts voulus avec Photomator : pas de ligne « File Name » (la recherche de la barre
        d'outils couvre noms et mots-clés) ; libellés et icônes de Qaama.
      Filtres enregistrés le 19/11/2026 (demande de Michaël) : « Save as Preset… » en bas du
      panneau de filtres, nom demandé par la fenêtre, puis une entrée par preset dans une
      section « Saved Filters » de la barre latérale ; clic droit : « Rename Preset… » et
      « Delete Preset ».
      - Choix : un preset = les réglages du panneau + la bibliothèque où il a été enregistré
        (Photos, un album, un dossier ou un sous-dossier), comme un album intelligent. Il n'y a
        pas de grille de toutes les bibliothèques à filtrer, et un preset « sans bibliothèque »
        n'aurait rien à montrer au clic. Pas de preset depuis la carte de toutes les
        bibliothèques (elle ne liste aucune photo) : à faire si le besoin se présente, au prix
        d'une `CombinedLibrarySource` par preset.
      - Chaque preset a sa propre source (`LibraryCatalog.library(for:)`, créée au premier
        clic avec les filtres déjà posés, gardée pour la session), comme la carte : filtrer
        dans un preset ne touche pas à ce que montre l'entrée « Photos » ou le dossier. Pour un
        dossier, la vue suit le catalogue sans scanner (`FolderLibrarySource.makeView()`), et
        la source du dossier est chargée à côté pour le scan et la surveillance.
      - Les filtres restent modifiables dans un preset, sans le modifier : revenir sur le
        preset le remontre tel qu'enregistré.
      - Mise à jour d'un preset (le même jour, validé par Michaël) : dans un preset, le bouton
        du panneau devient « Update Preset », bouton scindé du système (`Menu` avec
        `primaryAction`) dont la flèche ouvre « Save as New Preset… ». Actif seulement si les
        filtres ne demandent plus la même chose que le preset
        (`LibraryFilterSettings.asksTheSame`, qui ignore les valeurs derrière une case
        décochée). Annulable (« Update Filter Preset »).
      - Dates relatives (le même jour) : la ligne Date porte un sélecteur « Between » / « In the
        Last », le second avec un nombre et une unité (jours, semaines, mois, années),
        `RelativeDateSpan`. La plage va du même jour il y a N unités à la fin d'aujourd'hui.
        `LibraryFilters` reste en dates absolues (les sources n'ont rien appris) : c'est
        `LibraryFilterSettings.filters(now:)` qui calcule, et `LibraryFilterPanels` redemande
        aux bibliothèques concernées au changement de jour (`NSCalendarDayChanged`). Le panneau
        compare désormais la requête à ce qu'il avait demandé, pas à ce que ses réglages
        diraient maintenant, sinon minuit transformait « 30 derniers jours » en deux dates
        fixes. Un preset relatif est recalculé à chaque fois qu'on y vient. Champ optionnel
        dans le JSON : les presets déjà enregistrés se relisent.
        Non vérifié par moi : le bouton scindé et les champs dans le vrai popover, le passage
        de minuit avec l'appli ouverte (testé par horloge injectée seulement).
      - Édité / non édité (le même jour, demande de Michaël) : la case « Edited » devient la
        ligne « Edits » avec un menu « Edited » / « Not Edited » (`EditsFilter`). Dossiers :
        `hasEdit` du catalogue (une recette Qaama). Photos : « modifiée par n'importe quelle
        appli » (choix validé par Michaël, c'est aussi le sens du badge des vignettes), par le
        l'index local. Le prédicat natif `hasAdjustments` a été sondé d'abord et PhotoKit le
        refuse sur macOS 27 (journal du 19/11/2026 : « edited filter false ») : colonne
        `hasAdjustments` de `photosAsset` (migration v10, l'index repart de zéro, une
        demi-minute en fond), lue par `PhotosIndexer` avec le reste, et le filtre passe par la
        même recherche dans l'index que le texte et le lieu (liste d'identifiants). « Not
        Edited » donne une longue liste : 200 ms environ hors acteur principal d'après les
        mesures de la recherche (52 000 identifiants) ; à optimiser en `NOT IN` si ça gêne.
        Une retouche enregistrée fait repasser l'index (une seconde après) et relister.
        Non vérifié par moi sur la vraie photothèque.
      - Stockage : `FilterPresets.json` dans Application Support (`FilterPresetStore`), pas le
        catalogue, qui doit rester reconstructible. Enregistrer, renommer et supprimer sont
        annulables (la suppression ne demande donc pas confirmation).
      - Vérifié : tests du magasin (tri, fichier, annulation) et des sources propres aux
        presets ; mise en page du bouton et de la section par sonde hors écran. Non vérifié par
        moi, à confirmer par Michaël dans l'appli : l'alerte de nom à la fermeture du popover,
        le clic sur un preset (Photos, album, dossier), le menu contextuel, l'annulation.
      Sélection au clavier le 18/11/2026 (bogue signalé par Michaël : les flèches ne faisaient
      rien après un clic) : la grille prend le focus au clic (`.focusable()` + `@FocusState`,
      sans anneau), sinon la liste de la barre latérale garde les flèches et changerait de
      bibliothèque ; `.onKeyPress` sur les quatre flèches, ⇧ pour étendre depuis l'ancre.
      Haut et bas gardent la colonne en tenant compte des mois, qui commencent chacun une
      rangée (`DateTimeline.row(from:moving:columns:)`, testé) ; colonnes par l'arithmétique
      de `LazyVGrid` adaptative (`GridViewport.columns(forSide:)`). Non vérifié à l'écran par
      moi : à confirmer par Michaël (focus au clic, bord flou sous la barre d'outils intact
      avec `.focusable()` sur le `ScrollView`, nombre de colonnes juste). Validé par Michaël le
      même jour. Touche maintenue (signalé par Michaël : un seul pas puis plus rien) : les
      répétitions arrivaient bien toutes les 33 ms (journal), mais SwiftUI rappelle le
      gestionnaire de l'appui initial, dont le `@Binding` de la sélection garde la valeur de cet
      instant (les `@State` sont lus à jour) ; chaque répétition repartait de la même photo.
      Reproduit et corrigé dans une sonde : le gestionnaire passe par `AssetGridActions.move`,
      repointé à chaque mise à jour de la grille.
      Rectangle de sélection le 20/11/2026, demandé par Michaël (« pouvoir sélectionner les
      photos à l'aide d'un rectangle de sélection si le clic démarre sur une zone blanche »),
      pour toutes les mosaïques, celle d'un appareil comprise (même `AssetGridView`) :
      `GridMarquee`, un `DragGesture` posé en fond du contenu de la grille, donc atteint
      seulement là où aucune photo n'est dessinée (entre les vignettes, à côté d'une photo
      entière dans son carré, sous la dernière rangée : le contenu fait au moins la hauteur
      visible). Tout est dans le repère du contenu (espace nommé), où les cellules remontent
      leur cadre une fois posées, ce qui ne bouge pas au défilement ; les cellules sorties de
      l'écran pendant un tracé restent comptées. Sans touche il remplace la sélection, ⇧
      ajoute, ⌘ inverse ; un simple clic à côté des photos désélectionne, comme dans le
      Finder. Au-delà du haut ou du bas de la zone visible, défilement automatique
      (`scrollTo(y:)`, un quart du dépassement par pas de 16 ms, 60 pt au plus) et le
      rectangle suit. Seul le rectangle est observé, par la vue qui le dessine : la grille
      n'est mise à jour qu'au changement de sélection. Non vérifié à l'écran par moi (les
      gestes SwiftUI ne se pilotent pas dans la sonde) : à confirmer par Michaël (départ du
      tracé à côté des photos et pas sur elles, glisser d'une photo vers un album intact,
      défilement automatique sous la barre d'outils, bord flou de la barre intact).
      Validé par Michaël le même jour. Retour : en vignettes carrées, « ce n'est pas facile
      de trouver un endroit où commencer la sélection » (12 pt entre deux vignettes). Là où
      une photo ne se glisse nulle part (appareil, dossier, carte : pas d'albums), le tracé
      part aussi d'une photo, au-delà de 3 pt pour qu'un clic reste un clic ; dans Photos,
      glisser une photo la range dans un album, le tracé ne part donc que d'entre les photos.
      Retour suivant de Michaël : dans la photothèque, « la majorité des zones blanches entre
      les photos sélectionne déjà la photo ». Seule différence avec les dossiers : la vignette
      y est glissable (`.draggable`), supposée prendre les clics dans tout le carré. Puis
      « certaines lignes sont plus faciles, d'autres quasiment impossibles ». Sonde hors écran
      (60 vignettes carrées de 160 pt, test de `menu(for:)` point par point le long de lignes
      et de colonnes) : sans forme de contact, une cellule réclame bien plus que sa photo, et
      de façon inégale selon les rangées (une ligne entière, marges comprises ; deux rangées
      fusionnées sur une colonne), avec ou sans `.draggable`. Correction : `.contentShape` en
      dernier modificateur de `AssetGridCell`, le rectangle de la photo au centre du carré
      (`ThumbnailFit.displaySize` avec `asset.aspectRatio`) ; la même sonde trouve alors
      exactement 160 pt par photo et des espaces libres de 12 à 17 pt dans toutes les rangées.
      Mesuré pour le menu contextuel ; pour les gestes, à confirmer par Michaël.
      Pas suffisant : « quand je drag & drop entre la colonne 1 et 2 (quel que soit l'endroit
      sur l'axe Y), ça ne démarre jamais la sélection », avec 20 pt libres entre les colonnes.
      La sonde ne trouve aucune vue AppKit à cet endroit (seul `PlatformGroupContainer`) : le
      clic se perd dans l'arbitrage des gestes SwiftUI, que la sonde ne pilote pas, et le
      menu contextuel ne dit pas ce que voient les gestes. Changement d'approche : le geste
      n'est plus en fond, derrière les cellules (atteint seulement là où aucune ne prend le
      clic), mais en `simultaneousGesture` sur tout le contenu, et `GridMarquee` décide
      lui-même d'après les cadres des photos (la photo dessinée, plus le carré) si l'appui
      est sur une photo : il l'ignore alors là où la photo se glisse vers un album, et trace
      le rectangle ailleurs (ce qui remplace le second geste posé sur les cellules des
      appareils et dossiers). Validé par Michaël le même jour (« ça marche très bien »).
      Leçon : un geste posé en fond, derrière les cellules d'une grille paresseuse, ne reçoit
      pas tous les appuis là où rien n'est dessiné ; mieux vaut un geste simultané sur tout
      le contenu qui décide lui-même d'après les cadres.
      Correction le 2/12/2026, signalée par Michaël (« en mode Folders, souvent ça ne
      sélectionne rien », rectangle tracé autour de trois photos d'un mois) : `GridMarquee`
      n'avait plus les cadres de ces vignettes. Deux causes, reproduites dans une sonde
      minimale (`LazyVGrid` à sections) : quand l'identité d'une cellule change sans que sa
      rangée change (un mois dont l'identifiant change, des rangées qui passent d'un mois au
      suivant, courant pendant qu'un dossier est indexé), la nouvelle cellule déclare son
      cadre avant que l'ancienne soit dite disparue, et cette disparition effaçait le cadre
      de la rangée ; et une cellule sortie de l'écran puis revenue au même endroit n'est pas
      recréée, donc `onGeometryChange` ne redit rien (le cadre n'a pas changé) après que la
      disparition l'a effacé. Désormais chaque cellule garde son cadre dans un
      `GridCellPlace`, qui lui sert d'identité : seul l'auteur d'un cadre peut l'effacer
      (`GridMarquee` et `GridViewport`), et la cellule le redit à chaque `onAppear` ; elle
      le redit aussi quand la photo change dans le même carré. Vérifié dans la sonde (cadres
      présents après chaque cas), validé dans l'app par Michaël le même jour (« ça marche »).
      Leçon : dans une grille paresseuse, ne jamais tenir un registre par rangée avec
      `onGeometryChange` pour l'ajout et `onDisappear` pour le retrait sans identité de
      l'auteur : l'ordre des deux n'est pas garanti et le cadre n'est redit que s'il change.
- [x] Zoom de la mosaïque et mode d'affichage, cadré avec Michaël le 7/11/2026 : taille des
      vignettes réglable par un curseur dans la barre d'outils et par le menu View (⌘+ / ⌘−),
      et choix entre le carré rogné actuel et la photo entière dans un carré, sans rognage ;
      les deux réglages mémorisés entre les sessions (`@AppStorage`, comme l'inspecteur). La
      taille et le mode deviennent des entrées de `AssetGridCell` (règle `Equatable` dans
      AGENTS.md) ; `AssetThumbnailView` passe en `scaledToFit` avec une demande `aspectFit` à
      la source, et `LibraryAsset.aspectRatio` permet de réserver la place avant la vignette.
      Fait le 7/11/2026 :
      - `GridDisplay` (app) tient les clés de préférences, la plage 80–400 pt, le pas de 40 pt
        de Zoom In / Zoom Out (sur une grille de multiples, quelle que soit la position du
        curseur) et l'arrondi des pixels demandés au pas de 128 px : un glissement du curseur ne
        recharge les vignettes visibles qu'en franchissant un pas, et le prefetch Photos demande
        exactement la même taille (PhotoKit met en cache par taille et mode de contenu ; un
        changement de l'un ou l'autre vide son cache, `stopCachingImagesForAllAssets`).
      - `ThumbnailFit` (LibraryKit, `fill` / `fit`) est passé à `thumbnail(for:pixelSize:fit:)`
        et à `prefetchThumbnails(around:pixelSize:fit:)` ; l'ancienne signature reste en
        extension (`fill`) pour l'export, le dialogue de date et l'histogramme. Photos : mode de
        contenu `aspectFill` / `aspectFit`. Dossiers : Quick Look et `PreviewCache` ajustent dans
        une boîte, donc en mode carré la boîte demandée a le rapport de la photo (petit côté =
        côté du carré, rapport borné à 4 pour les panoramas) ; avant, la vignette d'une photo
        non carrée était demandée au carré puis agrandie à l'affichage, donc légèrement floue.
        Tests : `ThumbnailFitTests`.
      - Les commandes du menu View ne sont actives que lorsque la mosaïque est à l'écran (valeur
        de focus `hasAssetGrid`), pas dans l'éditeur.
      - En mode photo entière, la sélection et les badges suivent le rectangle de la photo, pas
        le carré ; une fois les pixels chargés, leur rapport l'emporte sur `aspectRatio` (une
        photo recadrée par une recette change de forme) : léger saut dans ce cas, accepté.
      - Vu par Michaël le 7/11/2026 : le curseur marche ; ses icônes touchaient les bords de la
        capsule Liquid Glass (la barre d'outils dessine la capsule sur les bornes de la vue) :
        marge horizontale de 8 pt ajoutée. Icônes de grille gardées plutôt que des loupes, qui
        diraient « zoom de l'image » : le curseur choisit entre beaucoup de petites vignettes et
        peu de grandes.
      - Pincement sur la grille (8/11/2026, à la demande de Michaël) : `MagnifyGesture` en
        `simultaneousGesture` sur le `ScrollView`, borné à la plage du curseur ; macOS distingue
        le défilement à deux doigts du pincement, pas de déclenchement en scrollant attendu. La
        rangée du haut reste en place quel que soit le moyen de zoomer (pincement, curseur,
        menu) : `GridViewport` relit la géométrie du défilement (`onScrollGeometryChange`, objet
        simple pour ne pas reconstruire la grille à chaque image), retrouve la première photo
        visible par l'arithmétique des colonnes adaptatives de `LazyVGrid`, et
        `ScrollPosition.scrollTo(y:)` replace cette photo à la nouvelle taille. Ancrage sur la
        photo sous le pointeur : plus tard, si le besoin se fait sentir.
        Bogue vu par Michaël le 8/11/2026 : en agrandissant, la grille défilait parfois nettement
        vers le haut. Cause : l'ancre était recalculée à chaque image depuis la position rapportée
        par `onScrollGeometryChange`, qui a une image de retard sur le `scrollTo` précédent ; lue
        avec la nouvelle hauteur de rangée, elle donnait une rangée plus petite à chaque pas, et
        l'erreur se cumulait (produit des rapports de hauteurs : moitié de la position pour un
        zoom ×2). Correction : l'ancre (première photo de la rangée du haut, fraction de rangée)
        est fixée au premier changement d'un zoom continu et chaque position en découle ; elle
        est abandonnée quand la position rapportée n'est pas celle demandée (défilement de
        l'utilisateur), jamais pendant un pincement.
        Second défaut vu par Michaël le 8/11/2026 : léger défilement vers le bas en agrandissant,
        surtout en haut de la grille. Mesuré par sonde (journal OSLog, fenêtre de 550 pt) : au
        repos `ScrollGeometry.visibleRect.minY` et `contentOffset.y` valent -52 (la hauteur de la
        barre d'outils, `contentInsets.top`, la grille passant dessous sur macOS 27), et
        `ScrollPosition.scrollTo(y: 500)` aboutit à `visibleRect.minY = 448` : `scrollTo(y:)`
        place la coordonnée demandée en haut de la zone sûre, sous la barre. La position lue
        s'exprime donc en `visibleRect.minY + contentInsets.top` pour être dans le repère de
        `scrollTo`, ce qui absorbe aussi la bannière d'indexation. La même sonde confirme les
        formules de `GridViewport` : 7 colonnes calculées et mesurées pour 821 pt de large et des
        vignettes de 95,3 pt, pas de rangée 107,3 pt mesuré = côté + 4 + 8.
        Troisième retour de Michaël le 8/11/2026 : encore un défilement vers le bas en
        agrandissant, vers le haut en réduisant. Ce n'est plus une erreur de calcul mais l'effet
        de l'ancrage en haut : la rangée du haut fixe, tout ce qui est sous le pointeur coule vers
        le bas quand les vignettes grossissent. Photos ancre sur la photo sous le pointeur ; fait
        de même : `MagnifyGesture.Value.startLocation` (repère du `ScrollView`, dont l'origine est
        sous la barre d'outils, donc moins `contentInsets.top`) donne la photo (colonne par le pas
        de colonne, rangée par le pas de rangée) et sa distance au haut de la zone visible, que
        chaque position recalculée conserve. Curseur et menu, sans pointeur : ancrage sur la
        photo au centre de la zone visible.
        Toujours là après ça (Michaël, 8/11/2026). Sondes (zoom simulé par pas de 8 pt, cadre
        de la cellule ancrée relevé par `onGeometryChange` dans l'espace `.scrollView`) :
        (1) le `scrollTo(y:)` est bien appliqué (2052,3 demandé, 2052,5 obtenu), mais la cellule
        n'atterrit à la position calculée qu'au premier pas et après un changement du nombre de
        colonnes ; aux autres pas elle dérive de 100 à 150 pt. La hauteur de contenu de la
        `LazyVGrid` continue d'augmenter pendant une seconde après chaque pas (13,93 M → 15,41 M
        pour 74 007 photos, loin des 17,5 M attendus) : la grille garde des hauteurs estimées pour
        les rangées hors écran et les fait converger peu à peu, donc un décalage calculé à partir
        de rangées uniformes tombe n'importe où. Leçon : avec une grille paresseuse, positionner
        par identité, jamais par décalage.
        (2) Réécriture : `.scrollTargetLayout()` sur la grille, cadres réels des cellules visibles
        remontés au `GridViewport` (`onGeometryChange(.scrollView)`, closure stable dans
        `AssetGridActions` pour garder la cellule `Equatable`), cellule ancrée = celle sous le
        point, et `ScrollPosition.scrollTo(id:anchor:)` avec un `UnitPoint` tel que le haut de la
        cellule tombe à `u × (conteneur − cellule)`. Mesuré : l'alignement se fait dans tout le
        conteneur, zone sous la barre d'outils comprise (948 pt visibles mais 1 000 pt
        d'alignement, écart constant de 16 pt corrigé en prenant `containerSize.height`), et
        l'espace `.scrollView` des cadres a la même origine. Résultat : cellule à 2,5 pt de la
        position visée à chaque pas, sans dérive, retour symétrique. L'ancre est abandonnée à la
        fin du pincement ou après 400 ms sans changement (curseur, menu), plus de comparaison de
        décalages. À confirmer par Michaël avec un vrai pincement : `startLocation` est supposé
        dans le même espace que les cadres (origine sous la barre d'outils) ; sinon, un saut
        unique d'une hauteur de barre au début du geste le trahira.
        Validé par Michaël le 8/11/2026 (« parfait »). Ajouts le même jour à sa demande : bouton
        bascule carré / photo entière dans la barre d'outils (`Toggle` en style bouton à côté du
        curseur ; Michaël n'aimait pas le symbole `aspectratio`, donc symbole dessiné
        (`ThumbnailFitSymbol`, une `Shape` remplie avec la règle pair-impair) : un cadre carré
        et dedans une photo qui le remplit ou une photo paysage avec des bandes, animée de l'un
        à l'autre), et animation des vignettes au changement de mode
        (`.animation(.snappy, value: fit)` sur la vignette, donc valable aussi depuis le menu
        View ; la préférence passe par `@AppStorage`, dont la mise à jour ne porte pas la
        transaction d'un `withAnimation`). Non vérifié à l'écran
        par moi : à confirmer par Michaël (réception du pincement par le `ScrollView`, stabilité
        de la rangée du haut, affichage de ⌘+ sur clavier français, netteté des vignettes de
        dossier en mode carré).
- [ ] Navigation par date, demandée par Michaël le 10/11/2026 (« je sais que ce voyage était en
      mai 2017, ou peut-être juin ») : plutôt que les vues Years / Months d'Apple Photos (sélection
      de photos clés, mise en page en mosaïque), une seule grille continue avec trois repères,
      valables pour Photos, ses albums et les dossiers dès que le tri est par date de prise de vue.
      Fait le 10/11/2026 :
      - **Socle** : `DateTimeline` (LibraryKit), les mois d'un listage et les rangées de chacun,
        construit en une passe sur les dates dans l'ordre du listage (le calendrier n'est
        interrogé qu'au changement de mois : 34 ms pour 74 000 dates en Debug). Les photos sans
        date forment leur propre section. `LibrarySource.timeline`, nil hors tri par date.
        Dossiers : calculé à chaque livraison du catalogue (éléments en mémoire). Photos :
        PhotoKit n'a pas de requête « nombre par mois », les dates sont lues dans le
        `PHFetchResult`, ce qui reste exact avec un album, un filtre ou une recherche.
      - **Mesures sur la photothèque de Michaël** (74 002 photos, 237 mois, Debug) : les
        1 000 premières rangées lues à l'affichage du listage en 21 ms (listage complet 157 ms,
        comme avant), toutes les dates en 1,6 s hors du fil principal. Entre les deux, la
        timeline est partielle (`isComplete` faux, une section « en attente » pour le reste) :
        la grille a ses en-têtes tout de suite et les vignettes du haut ne sont pas recréées à
        l'arrivée du reste, les sections étant identifiées par leur mois et non par leurs
        rangées.
      - **Changements de la photothèque** : Photos en signale toutes les une à deux secondes
        pendant ses analyses ; relire 74 000 dates à chaque fois ne finirait jamais. Les dates
        ne sont relues que si des photos sont ajoutées, retirées ou déplacées, ou si une photo
        modifiée a quitté son mois ; l'ancienne timeline reste en place pendant la relecture,
        ajustée au nombre de rangées (`fitted(to:)`), donc décalée de quelques rangées pendant
        1,6 s au plus.
      - **Grille** : `LazyVGrid` en sections avec `pinnedViews: [.sectionHeaders]`, cellules
        toujours identifiées par leur rangée. Sonde hors écran avant de s'engager (74 000
        cellules, 125 sections épinglées) : un saut `scrollTo(id:anchor:)` vers une rangée
        lointaine arrive en 25 ms, au point près. Leçon de la même sonde, dans une vraie fenêtre
        `WindowGroup` : le repère `.scrollView` commence sous la barre d'outils (et sous le
        bandeau d'indexation), pas en haut de la fenêtre ; les en-têtes s'épinglent à y = 0 de
        ce repère et `containerSize` exclut déjà la barre. Le commentaire de `GridViewport`
        disait l'inverse : corrigé, et le centre d'ancrage du zoom est maintenant le vrai centre
        de la zone visible (il était 26 pt trop bas).
      - **Mois affiché** dans la barre d'outils (`MonthButton`) : `GridViewport` calcule la
        première rangée visible sous l'en-tête épinglé une fois par image (pas une fois par
        cellule), et `TimelineNavigator` n'est écrit que quand le mois change : seul le bouton
        se redessine pendant le défilement.
      - **Sélecteur de mois** (`MonthPicker`, bouton de la barre d'outils ou View › Go to
        Month…, ⇧⌘T comme Go to Date de Calendrier) : tableau années × mois. Un clic amène le
        premier rang du mois juste sous son en-tête ; le sélecteur reste ouvert pour essayer le
        mois voisin. Première version : cases teintées selon le nombre de photos, nombre écrit
        dedans. Vu par Michaël le 10/11/2026 : « assez violent visuellement », une navigation
        plus simple suffit, tant pis pour les nombres. Refait le jour même en tableau sobre :
        noms de mois en texte (plus besoin de remonter à l'en-tête de colonne, où J, M et A
        étaient ambigus), mois sans photo estompés, mois affiché sur fond d'accent, survol
        discret ; le nombre de photos n'apparaît plus que sous le tableau, pour le mois survolé.
        Vu de nouveau le même jour : « la répétition est un peu dérangeante » (Jan Feb Mar… sur
        chaque ligne). Troisième version : les années en colonne à gauche, les douze mois de
        l'année choisie écrits une seule fois à droite (3 × 4) ; cliquer une année y amène la
        grille et montre ses mois.
      - **En-têtes et dates affichées**, revus le 10/11/2026 après essai par Michaël : le
        bandeau de mois épinglé sous la barre d'outils « ne s'intègre pas très bien ». Les
        en-têtes ne sont plus épinglés : un simple titre au-dessus de la première rangée du
        mois, sans fond. À la place, le sous-titre de la fenêtre donne la plage de dates des
        photos à l'écran, comme Apple Photos (« Oct 10 – Nov 2, 2021 », puis les compteurs).
        `GridViewport` donne la première et la dernière rangée visibles ; la plage n'est écrite
        dans `TimelineNavigator` que quand son texte change, et le sous-titre est posé par une
        petite vue à part (`GridSubtitle`, `navigationSubtitle` remonte d'une vue en
        arrière-plan : vérifié par sonde sur `NSWindow.subtitle`), pour que le défilement ne
        réévalue pas `LibraryContentView`.
      - Vérifié : tests (`DateTimeline`, timelines des sources dossier et d'exemple), rendu des
        vraies vues hors écran avec la bibliothèque d'exemple (en-têtes, saut à mai 2017 signalé
        en 56 ms, tri par note sans en-têtes et bouton désactivé, sélecteur), durées ci-dessus
        dans les journaux. Non vérifié à l'écran : la fluidité du défilement dans la vraie
        photothèque pendant et après la lecture des dates, l'allure de l'en-tête épinglé sous la
        barre Liquid Glass (matériau `.bar`), l'ouverture du popover depuis la barre d'outils,
        ⇧⌘T, le comportement pendant une synchronisation de Photos.
      - Pistes : cartes de mois avec photo de couverture façon Apple (favorite ou mieux notée,
        sinon une photo du jour le plus fourni), filtre par période, « mai 2017 » tapé dans la
        recherche, clic sur un en-tête pour sélectionner le mois.
- [x] Hiérarchie de dates dans la barre latérale, proposée par Michaël le 02/12/2026 (« pouvoir
      déplier une année, puis un mois, puis éventuellement un jour », à côté du choix de date de
      la barre d'outils). Direction retenue le même jour : **une portée, pas un saut** (« c'est
      comme un filtre ») : ouvrir « juin 2017 » ne montre que les photos de juin 2017, ce que le
      sélecteur de mois ne fait pas ; un arbre qui ne ferait que défiler la grille doublerait
      `MonthPicker`. Et **une seule entrée qui mêle les sources** plutôt qu'un arbre par
      bibliothèque (« ça me va très bien de mêler les sources si c'est possible ») : les dossiers
      sont souvent déjà rangés par date (`ImportLayout`), et un arbre par dossier racine
      allongerait la barre latérale.
      - Faisabilité vérifiée dans le code : c'est la mécanique de la carte.
        `CombinedLibrarySource` ne liste rien sans groupe et tisse par date les listages de ses
        membres ; une période remplace le groupe, chaque membre la filtrant lui-même par
        `LibraryFilters.captureDates`, que les deux sources savent déjà faire (prédicat PhotoKit,
        SQL du catalogue). Le tissage, abandonné pour toute la photothèque (1,3 s par lecture des
        dates), ne porte que sur les photos de la période.
      - L'arbre lui-même sans lire PhotoKit : les dates des dossiers sont dans le catalogue
        (`item`), celles de Photos dans l'index (`photosAsset.captureSecond`). Années et mois
        calculés à l'ouverture de l'entrée, hors acteur principal ; jours à l'ouverture d'un
        mois. À exclure : la corbeille de Photos (`PhotosTrash`), les moitiés JPEG des paires.
        Index de Photos incomplet : arbre partiel, à signaler comme le fait la timeline.
      - Tranché par Michaël le 02/12/2026 :
        - La période **s'ajoute** aux filtres du panneau (« ça me va d'additionner les 2 »).
          Michaël propose de griser dans le calendrier du filtre ce qui sort de la période (2018
          quand 2017 est ouvert) : oui, par le composant système, `DatePicker(in:)` sur From et
          To bornés à la période, et les valeurs ramenées dans la période quand elle change. Le
          mode « Last N days » croisé avec une année ancienne ne donne rien : à voir à l'usage
          s'il faut le masquer dans Dates.
        - **Pas de nombres** de photos dans l'arbre (« pas très utile »).
        - Entrée nommée **Dates**, placée **près de Map**.
        - **Années et mois d'abord** ; les jours « faut voir ». From / To bornés au mois ouvert
          donnent déjà une plage de jours, ce qui couvre une partie du besoin.
      - Fait le 02/12/2026 (années et mois) :
        - `CapturePeriod` (LibraryKit) : une année ou un mois du calendrier grégorien, dans le
          fuseau du Mac, quel que soit le calendrier affiché par le système (une année japonaise
          repart à chaque ère : un numéro d'année n'y nomme pas une seule année).
          `LibrarySelection.capturePeriod`, retenue au relancement comme les autres entrées.
        - `LibraryQuery.capturePeriod`, une portée et non un filtre (le panneau Filtre réécrit
          `filters`) : `CombinedLibrarySource` la change pour ses membres en dates, croisées avec
          celles du panneau (`clamped(to:)`, vide quand elles ne se rencontrent pas), et ne liste
          rien sans groupe ni période. `listedPeriod` dit quelle période la grille montre encore
          pendant le tissage de la suivante (`listingIsCurrent`, comme les sous-dossiers).
        - `LibraryCatalog.byDate` : troisième source combinée, avec ses propres vues de Photos et
          des dossiers (elle règle leur requête, comme la carte). `DatesLibraryView` reste d'une
          période à l'autre ; le titre de la fenêtre est celui de la période.
        - `CaptureYearList` : les années et les mois, lus dans le catalogue (`item`, date corrigée
          d'abord, sans jumeaux JPEG ni fichiers manquants) et dans l'index de Photos
          (`photosAsset.captureSecond`, moins la corbeille de Qaama), suivis par une observation
          GRDB à région constante (lue à côté de l'écrivain), relancée quand la corbeille change.
          Démarrée quand Dates est ouvert dans la barre latérale ou qu'une période est à l'écran,
          pas au lancement. Les jumeaux JPEG de Photos sont comptés : même seconde que leur RAW,
          donc même mois. Mesuré sur 74 000 photos et 237 mois : 35 ms en Debug, 16 ms en
          Release, hors acteur principal.
        - Panneau Filtre : From et To bornés à la période (`DatePicker(in:)`), jours ramenés dans
          la période à l'ouverture et à chaque changement
          (`LibraryFilterSettings.keepingDates(within:)` : coupés s'ils la chevauchent, toute la
          période s'ils la manquent). Pas de preset depuis Dates (aucun ne sait nommer une
          période).
        - Vérifié : tests (`CapturePeriodTests` : périodes, comptage des mois, lecture du catalogue
          et de l'index, suivi de la corbeille, tissage d'une période croisée avec le filtre,
          jours du panneau), sonde hors écran (arbre 2019 / 2018 › juin, février / 2017 ; grille
          de novembre 2023 tissée de deux sources, titre « November 2023 » ; passage à octobre,
          jours du panneau ramenés de 2026 à novembre puis à octobre). Non vérifié à l'écran : la
          vraie photothèque, le défilement de l'arbre, la carte d'une période, le retour à une
          période au relancement.
        - Limites : les photos sans date n'ont pas de période. Tant que l'index de Photos n'a pas
          tout lu (premier lancement), l'arbre ne montre que ce qu'il a lu. Les jours restent à
          voir à l'usage.
- [x] Ordre chronologique au choix, demandé par Michaël le 02/12/2026 (« ajouter une option dans
      les préférences pour afficher les photos de haut en bas ou de bas en haut pour l'ordre
      chronologique. Actuellement on a suivi l'ordre inverse de Apple Photos et de Photomator »).
      - Réglages › General › Library, « Newest photos » : At the Top (défaut, l'ordre suivi
        jusqu'ici) ou At the Bottom (Photos, Photomator). `ChronologicalOrder` dans LibraryKit ;
        `LibraryCatalog.chronologicalOrder` le donne à chaque source qu'il fabrique et à toutes
        celles déjà faites quand il change (`LibraryQuery.ordered(_:)` ne touche qu'un tri par
        date ; un tri par note ou par nom garde le sien). Le menu Sort de chaque bibliothèque
        peut toujours la retourner. Les cartes et appareils photo suivent aussi
        (`CameraDevices`, `CameraLibrarySource` qui honore désormais `ascending`, photos sans
        date toujours en dernier).
      - Une liste aux plus récentes en bas (`LibraryQuery.listsNewestLast`) s'ouvre sur sa fin,
        comme Photos : `GridPlace.end` (la dernière ligne, quelle qu'elle soit à l'arrivée),
        pris quand aucune place n'est demandée (première ouverture, grille revenue de la carte)
        et quand la requête change (filtre, sous-dossier, ordre retourné), sauf place en
        attente. La grille reste collée à la fin (`GridViewport.isPinnedToEnd`) tant que
        l'utilisateur ne fait pas défiler (`onScrollPhaseChange`) : une liste arrivée tard ou
        une photo ajoutée ne la décollent pas. Défilement par identité de la dernière cellule,
        jamais par décalage (hauteurs estimées du `LazyVGrid`).
      - Vérifié : tests (`ChronologicalOrderTests`, `LibraryQueryTests`, ordre d'un appareil),
        compilation, benchmark des vues (mêmes durées que `main` dans les mêmes conditions,
        machine chargée ce jour-là). Non vérifié à l'écran : l'ouverture en bas dans la vraie
        photothèque (74 000 photos) et dans un dossier en cours d'analyse, le retour à la fin
        après un filtre, le défilement à la molette qui décolle bien de la fin.
      - Plantage corrigé le 02/12/2026, signalé par Michaël (« je viens de passer dans les
        settings de "At the top" vers "At the bottom" et l'appli a fait directement un "Not
        responding" et a fini par planter ») : précondition d'AttributeGraph (`grow_region`) dans
        `LazySubviewPlacements.makeEstimatedScrollCompletionTranslation`, la grille paresseuse
        construisant toutes ses cellules. Cause : la grille défilait vers la fin dès le changement
        de requête, donc sur l'ancienne liste ; `ScrollPosition` gardait l'identifiant visé
        (ligne 73 999, section mars 2007). Photos répond 230 ms plus tard avec la liste
        retournée : mars 2007 est désormais en haut, sans cette ligne, et SwiftUI cherche la ligne
        dans la section en construisant tout. Leçon : **ne jamais viser une ligne d'une liste
        sur le point d'être remplacée** ; une cible dont la section survit sans elle est mortelle,
        une cible dont la section disparaît est ignorée. La grille attend désormais la nouvelle
        liste (`GridViewport.awaitListing(opensAt:)`, pris quand les mois ou la hauteur changent,
        ou après une seconde si rien ne change, les lignes étant alors les mêmes). Reproduit puis
        vérifié par le scénario `order` du benchmark des vues (`ScaleLibrarySource.readsDatesLate`
        : liste publiée 230 ms après la requête, mois des 1 000 premières lignes d'abord) : il
        plantait de la même façon, il passe ; 130 à 270 ms pour retourner 74 000 photos.
      - Même scénario : revenir à « At the Top » laissait la grille en bas, sur 2007. Une liste
        retournée s'ouvre maintenant sur son début (`GridPlace.start`, le bord haut).
- [ ] Appariement RAW + JPEG, détection des sidecars, mise à jour en direct des
      changements (Photos et système de fichiers).
      Fait le 30/10/2026 : appariement par nom (un RAW + une image non RAW dans le même
      répertoire), jumeau JPEG masqué par défaut avec option pour l'afficher, badge RAW /
      RAW+JPG sur les vignettes ; sidecars détectés et suivis depuis le 29/10. FSEvents le
      30/10/2026 : tout changement externe dans un dossier (Finder, import) relance un scan
      après 1,5 s de calme ; les écritures de Qaama lui-même sont ignorées. Côté Photos, pas de prédicat RAW dans PhotoKit : badge RAW par tuile
      visible (requête de ressources à la demande), puis index local des assets Photos (RAW,
      jumeau) construit en arrière-plan pour filtrer, et option « éditer le RAW » via la
      ressource alternative.
      Fait le 5/11/2026 : filtre RAW Only et option des jumeaux JPEG dans la photothèque Photos
      et ses albums, navigation aux flèches comprise (elle suit la requête), index local tenu à
      jour en arrière-plan. Conception dans `catalogue.md` §10. Mesures par une sonde temporaire
      dans l'app, sur la photothèque de Michaël (74 065 images, originaux surtout dans iCloud,
      build Debug) :
      - **Le RAW ne demande pas d'index.** Photos tient un album intelligent RAW
        (`smartAlbumRAW`) : 1 546 photos listées en 32 ms, identifiants énumérés en 34 ms.
        Comparé aux ressources de 2 000 assets et aux noms des 74 065 : aucun écart, paires
        RAW + JPEG comprises (79 paires en un seul asset dont le JPEG est l'original). Le filtre
        et le badge RAW sont donc complets sans attendre l'index.
      - **`PHAssetResource.assetResources(for:)` est trop lent pour un index** : 2,7 ms par
        asset en séquentiel (1,4 ms à chaud), 2,0 ms à quatre en parallèle, pareil en
        `userInitiated` et en `utility`, soit 200 s pour la photothèque. Pas d'API par lots.
      - **`PHAssetExtendedMetadata`** (macOS 27) chargé avec les assets
        (`prefetchAssetExtendedMetadata`) donne le nom d'origine et les mots-clés à 0,4 ms par
        asset (0,8 ms à la demande), quels que soient la taille des lots (200, 1 000, 5 000),
        leur dispersion et la priorité (0,41 ms en `utility`, 0,44 en `userInitiated`) : la
        priorité basse ne coûte rien ici, contrairement au décodage RAW. Mêmes noms que par les
        ressources sur 500 assets. Énumérer les 74 065 identifiants : 1,6 s.
      - **Filtrage par prédicat** `localIdentifier IN` la liste des RAW : 47 ms (59 ms sans
        filtre), `NOT IN` 80 ms, `index(of:)` correct, exact dans les 787 albums (84 contiennent
        des RAW). `fetchAssets(withLocalIdentifiers:options:)` fait aussi bien mais sans portée
        d'album. On garde donc un `PHFetchResult` (listage paresseux, tri natif, albums).
      - **Index** : table `photosAsset` du catalogue (nom, seconde de prise de vue, RAW),
        construite par lots de 1 000 en priorité `utility` : 37 s pour 74 065 photos, grille
        utilisable pendant ce temps. Il sert à reconnaître les paires RAW + JPEG stockées en deux
        assets (37 RAW et 38 JPEG chez Michaël, des Canon `IMG_…`), masquées par défaut comme
        dans les dossiers ; l'option n'apparaît que s'il en existe. Tant que la passe tourne,
        le sous-titre donne l'avancement et un bandeau prévient que des jumeaux peuvent encore
        apparaître.
      - **Reprise et mise à jour** par l'historique persistant de PhotoKit
        (`PHPersistentChangeToken`, 608 octets archivés, et l'observateur de macOS 27) : un seul
        chemin au lancement et en direct. Le jeton n'est enregistré qu'en fin de passe, une passe
        interrompue reprend donc sur les assets absents de l'index. Relancement vérifié : rien
        à relire, puis 3 assets relus en 59 ms après un changement.
      - **Lancement** : l'ensemble RAW de la session précédente est lu dans le catalogue (34 ms)
        puis corrigé par l'album intelligent en tâche de fond ; le lire d'abord dans PhotoKit
        retardait le premier listage (350 à 370 ms de l'accès au listage, contre 160 ms).
      - Leçons : l'accès dispersé à un `PHFetchResult` (`objects(at:)` sur des index épars)
        coûte 2,8 ms par asset contre 0,02 ms en continu ; GRDB refuse d'écrire dans une tâche
        annulée (`CancellationError`) ; les durées du lancement qui suit une recompilation
        (demande d'accès Photos) ne sont pas représentatives, mesurer au lancement suivant.
      Recherche par nom de fichier et par mot-clé dans Photos et ses albums, le 6/11/2026 :
      - Les mots-clés sont lus dans la même passe que les noms (`PHAssetExtendedMetadata`) et
        rangés dans leur table (`photosAssetKeyword`, une ligne par photo et mot-clé). La
        migration vide l'index, reconstruit en 43 s avec les mots-clés (37 s sans).
      - Recherche par sous-chaîne, sans casse ni accents (texte « plié » à l'indexation, simple
        `LIKE` ensuite), chaque mot devant se trouver dans le nom ou dans un mot-clé : 6 à 19 ms
        sur 74 065 photos, quel que soit le nombre de résultats. Choisie plutôt que FTS5, qui ne
        cherche que par début de mot : « 1234 » ne trouverait pas `DSCF1234.RAF`. Les dossiers
        ont été alignés le même jour à la demande de Michaël : même règle partagée
        (`SearchText`), colonnes pliées dans `item`, table FTS5 `item_fts` retirée par migration.
      - Le listage PhotoKit ralentit avec la taille de la liste d'identifiants : 39 ms pour
        22 résultats, 50 ms pour 2 000, 100 ms pour 15 600, 200 ms pour 52 000 (« img »), sans
        exception ni erreur, et pareil dans un album. `NOT IN` coûte autant à taille égale :
        passer par le complément ne gagnerait que la moitié dans le pire cas, non retenu. Le
        listage d'une recherche se fait donc hors du fil principal, 150 ms après la dernière
        frappe ; RAW Only, jumeaux et recherche sont réunis en une seule liste avant PhotoKit.
      - La recherche suit l'index : un mot-clé modifié dans Photos ou dans Qaama est relu par la
        passe incrémentale puis la recherche en cours est relancée ; pendant une construction,
        le bandeau dit que la recherche ne couvre que les photos déjà indexées.
      Reste : tri par nom (demande un second chemin de listage, PhotoKit ne
      triant pas ainsi). Filtres EXIF (objectif,
      focale) : PhotoKit ne les expose pas et lire l'en-tête exige l'original sur le disque, or
      ceux de Michaël sont surtout dans iCloud. Essai du 3/12/2026, à la demande de Michaël
      (`Experiments/photos-preview-exif`, 300 photos sur 74 334, réseau interdit) : pas d'aperçu
      local avec métadonnées, toute demande de données vise le fichier pleine taille et échoue
      (3164, réseau requis) quand l'original est dans iCloud ; les aperçus ne sortent que décodés,
      sans en-tête. Originaux présents : 32 %, en-tête lu en 1 ms sur le premier morceau du
      fichier. Reste donc une couverture partielle affichée comme telle : passe de fond sur les
      originaux déjà sur le disque, plus chaque photo ouverte dans l'éditeur.
      Arbitrage de Michaël le même jour, au vu de l'essai : « je pense qu'on va être obligé
      d'abandonner pour Photos. On gardera que pour les photos de dossier ». Filtres EXIF
      (boîtier, objectif, ouverture, vitesse, ISO) prévus pour les dossiers seulement, sur les
      colonnes que le catalogue tient déjà ; Photos ne déclare pas la capacité de requête.
      Fait le 3/12/2026 : lignes Camera et Lens (menus des boîtiers et objectifs du dossier,
      `LibrarySource.cameraChoices()`), Aperture, Shutter Speed et ISO (deux valeurs d'une
      échelle, `ExposureScale`, bornes élargies de 4 % parce que les boîtiers arrondissent et
      les téléphones donnent 1/121 s, extrémités ouvertes). Capacité `.cameraSettings`, que la
      carte et les dates perdent dès qu'une photothèque Photos en fait partie.
      Filtre par type de fichier, fait le même jour, à la demande de Michaël, avec ses arbitrages
      sur les points ouverts : une paire RAW + JPEG s'affiche quand on filtre sur JPEG (« oui on
      affiche si on filtre sur JPEG »), les variantes d'un format sont regroupées (« oui »), et
      le filtre RAW devient une valeur de celui-ci (« oui »). `PhotoFileType` (RAW, JPEG, HEIF,
      PNG, TIFF, autre) remplace `rawOnly` ; le RAW vient d'`isRAW`, le reste du type UTType :
      `item.fileType` pour les dossiers, nouvelle colonne `photosAsset.fileType` pour Photos
      (`PHAsset.contentType`, public depuis macOS 26, lu sans requête par photo ; migration v13,
      l'index se reconstruit). RAW seul garde l'album RAW de Photos, complet dès la première
      seconde ; les autres types attendent l'index, avec bandeau pendant sa construction. Les
      préréglages enregistrés avec la case RAW se relisent en File Type = RAW (décodage tolérant
      de `LibraryFilterSettings`, qui lit aussi ceux d'avant chaque nouveau filtre).
      Passe d'index complète avec le type lu en plus : 41,9 s pour 74 334 photos (journal).
      Leçon, même jour, sur un retour de Michaël (« parfois le filtre est un peu long à appliquer
      […] on n'a aucun retour visuel ») : le journal montrait 9,2 s pour 71 PNG. Pour chercher le
      jumeau JPEG d'un RAW, SQLite prenait l'index sur `isRAW` (toutes les lignes non RAW pour
      chaque RAW) au lieu de celui des paires : 12,3 s mesurées sur une copie du catalogue,
      80 ms avec `INDEXED BY photosAsset_pair`. Une sous-requête corrélée sur `photosAsset` se
      vérifie avec `EXPLAIN QUERY PLAN` sur une copie du vrai catalogue. Retour visuel ajouté
      aussi : `LibrarySource.isApplyingQuery` (la liste en place n'est pas celle de la requête
      courante), une roue dans l'en-tête du panneau et « Filtering… » dans le sous-titre, après
      300 ms pour ne pas clignoter (`settled(_:into:)`).
      Filtre par taille, le 20/12/2026, à la demande de Michaël (« un filtre par taille de
      photo […] la taille maximale entre la largeur et la hauteur […] "more than", "less
      than" »). Ses arbitrages : « Long Edge / Short Edge » plutôt que largeur et hauteur (« ton
      vocabulaire, que je préfère » ; un filtre portrait / paysage viendra dans un 2e temps),
      « At Least / At Most » comme la note, mégapixels en plus des pixels (« on va voir ce que
      ça donne »), taille de l'original (un recadrage de Qaama n'y change rien).
      `PixelSizeFilter` écrit une seule condition pour SQLite et `NSPredicate`, sans `MAX` ni
      `MIN` (côté long ≥ N ⇔ largeur ≥ N OU hauteur ≥ N). Dossiers : colonnes `pixelWidth` et
      `pixelHeight` du catalogue (orientation appliquée), donc rien avant la seconde phase du
      scan. Photos : `PHAsset.pixelWidth`, natif ; la sonde au chargement dit côtés acceptés,
      produit largeur × hauteur refusé : pas de mégapixels pour Photos (capacités `.pixelSize`
      et `.megapixels` séparées, le panneau n'offre que ce que la source sait). Les dimensions
      de l'original passeraient par `PHAssetResource`, 200 s pour la photothèque (voir plus
      haut) : Photos filtre sur celles de `PHAsset`, peut-être celles de la version retouchée.
      Piste si les mégapixels manquent côté Photos : stocker `pixelWidth` et `pixelHeight` dans
      l'index (lus sans coût, l'asset est déjà chargé), au prix d'une migration et d'une passe.
      Arbitrage de Michaël le même jour : « pas grave pour le filtre sur Photos qui s'applique sur
      la version retouchée » et « c'est très bien en pixels finalement » : piste laissée de côté.
      Filtre par orientation, le 21/12/2026, à la demande de Michaël (« un filtre orientation
      "portrait / landscape" ») : le 2e temps annoncé avec la taille. Carré ajouté en 3e choix,
      sans quoi les photos carrées ne seraient jamais trouvables. `OrientationFilter` écrit la
      comparaison des deux colonnes pour SQLite et `NSPredicate`, mêmes dimensions que la taille
      (orientation appliquée, original). Photos : comparer deux clés de `PHAsset` n'est pas
      documenté ; la sonde au chargement teste le prédicat tel qu'il est écrit (capacité
      `.orientation`, le journal dit « orientation true/false »), et sans elle la ligne ne
      s'affiche pas pour Photos. Résultat au lancement : « orientation false », comme les
      mégapixels. Arbitrage de Michaël le même jour : « oui, stocke les dimensions dans l'index
      de Photos ». Migration v14 : `photosAsset.pixelWidth` et `pixelHeight` (lus sans coût dans
      la passe, l'index se reconstruit) ; mégapixels et orientation passent par
      `PhotosIndexStore.search` quand PhotoKit les refuse, les côtés restent natifs. Pendant la
      reconstruction, ces filtres ne couvrent que les photos déjà indexées (avis dans la fenêtre,
      comme pour les autres filtres de l'index).
      Ordre du panneau revu le 22/12/2026, à la demande de Michaël (« revoir un peu l'ordre des
      filtres […] Est-il nécessaire de les regrouper ? ») : quatre groupes séparés par un filet,
      sans titre ni repli (un filtre actif y serait caché) : tri (note, drapeau, favoris,
      retouches), date et lieu, fichier, prise de vue. Celle-ci en dernier : Photos ne l'a pas,
      et le reste garde sa place d'une bibliothèque à l'autre. Sans filet entre les lignes, le
      détail d'une ligne cochée s'aligne sous son titre. « Show JPEG Twins of RAW Files », qui
      n'est pas un filtre, passe dans le menu View (`PairedJPEGsAction`), accord de Michaël.
      Puis, à l'essai (« est-ce que la fenêtre ne te paraît pas un peu large ? », et la carte
      « devrait peut-être prendre toute la largeur ») : panneau de 320 à 280 points, menus de la
      note passés sous leur ligne, « ISO » retiré des valeurs, carte sur toute la largeur.
      Le champ de recherche resté décalé au-dessus d'elle (« ne me semble pas bien placé ») : tout
      le bloc du lieu prend la largeur, et l'indication « or click the map » passe dans le champ.
- [ ] Inspecteur : métadonnées EXIF, histogramme, localisation (MapKit).
      Fait le 30/10/2026 : EXIF lu sur l'original (boîtier, objectif, exposition, dimensions,
      date) et histogramme RGB (`CIAreaHistogram` sur un échantillon 512 px, comptage en sRGB,
      bins de bord en murs d'écrêtage). Reste : localisation, et revoir le design de
      l'histogramme (Michaël le trouve inhabituel par rapport aux autres logiciels : prévoir
      luminance, échelle, lissage, indicateurs d'écrêtage à la Lightroom).
      Fait le 30/11/2026, à la demande de Michaël (« comme dans Lightroom, 2 petits triangles
      dans l'histogramme […] Passer la souris dessus montre les zones 100 % noires ou 100 %
      blanches (cramées) de la photo en surbrillance […] Afficher conditionnellement les
      triangles ») : `ClippingOverlay` (RenderEngine) trouve les pixels dont les trois canaux
      tombent dans la première ou la dernière case de l'histogramme (0 ou 255 à l'export 8 bits),
      sans noyau maison (`CIMaximumComponent` / `CIMinimumComponent`, seuil par `CIColorMatrix`).
      Un seul canal saturé n'est pas compté : c'est une couleur vive, que les murs de
      l'histogramme montrent déjà. `Histogram.clipping` dit quelles zones existent (même
      échantillon 512 px, donc quelques pixels isolés peuvent passer inaperçus), un triangle
      par zone n'apparaît que dans ce cas ; au survol dans l'éditeur,
      `EditorModel.highlightedClipping` teinte le canevas (noirs en bleu, blancs en rouge,
      comme Lightroom). Une zone qui cesse d'être écrêtée sous le pointeur est retirée par le
      modèle : le triangle disparu ne signale jamais la sortie du pointeur. Dans le panneau Info
      de la mosaïque, les triangles informent sans survol (pas de canevas). Aspect vérifié
      hors écran ; le survol reste à vérifier dans l'app.
      Le même jour, retour de Michaël (« faire en sorte que ça soit cliquable pour qu'on puisse
      continuer à faire des changements alors que ce mode est actif ») : un clic sur un triangle
      garde sa zone teintée (`ClippingHighlight` : `pinned` au clic, `hovered` au survol). Le
      triangle d'une zone gardée est encadré et reste affiché, atténué, quand plus rien n'est
      écrêté, pour pouvoir l'éteindre ; le choix suit de photo en photo (`EditorSession.show`)
      mais n'est pas gardé d'une ouverture de l'éditeur à l'autre. Puis, proposé à Michaël
      qui demandait s'il fallait un raccourci et une entrée de menu (« parfait ») : une seule
      entrée cochable View › Show Clipping, touche J comme Lightroom, qui allume ou éteint les
      deux zones ensemble (les triangles restent le moyen d'en choisir une) ; l'infobulle des
      triangles rappelle la touche.
      Fait le 6/11/2026 : le panneau Info existe aussi en mosaïque, dans la colonne de droite
      (même réglage d'affichage que l'inspecteur de l'éditeur, même bouton et ⌥⌘I). Un clic sur
      une vignette y montre l'histogramme et les informations de la photo sans l'ouvrir :
      `LibrarySource.details(for:)` (dossiers : catalogue, sinon en-tête lu sur place ; Photos :
      nom, dimensions et date depuis la base, EXIF seulement si l'original est sur le disque,
      demandé sans accès réseau, sinon une note dit qu'il est dans iCloud et un bouton Download
      Original le fait télécharger à la demande, `allowingDownload`), `AssetInfoModel`
      dans EditorKit, histogramme calculé sur la vignette 512 px (donc l'aperçu du boîtier pour
      un RAW non retouché). Avec plusieurs photos sélectionnées, le panneau donne leur nombre.
      Le même jour, à la demande de Michaël : note, drapeau et mots-clés dans ce panneau
      (lecture et modification), menus Image › Rating et Image › Flag pour la sélection de la
      mosaïque ou la photo ouverte dans l'éditeur (valeur de focus `decisionsAction`). Les
      touches 0 à 5, P, X, U sont portées par ces seuls éléments de menu, plus par des boutons
      cachés : deux porteurs du même raccourci se déclencheraient tous les deux. À vérifier à
      l'écran : que ces touches sans modificateur n'agissent pas pendant une saisie (recherche,
      mots-clés). Et
      sélection multiple jusqu'à 50 photos : chaque ligne montre ce qui est commun, « Mixed »
      sinon (`InfoSummary`), la date devient une plage ; une note ou un drapeau va à toutes les
      photos, un mot-clé ajouté ou retiré l'est sur toutes, ceux que seules certaines ont ne
      bougent pas. Écriture en une étape annulable par `MetadataEditing.apply`
      (`LibraryDecision`, partagé avec l'éditeur). Borne de 50 : lire les détails d'une photo
      de Photos coûte 15 à 120 ms (journal de Michaël), et résoudre des milliers de photos à
      chaque mise à jour figerait la fenêtre ; au-delà le panneau ne donne que le nombre. Les
      détails déjà lus sont gardés tant que la sélection ne change pas (une note ne relit pas
      les fichiers). Journal « Compared N photos in … ms ». Non vérifié à l'écran : les
      écritures sur la vraie photothèque. Piste si la borne gêne : pour les dossiers, lire le
      catalogue au lieu des fichiers.
      Note et drapeau dans les menus, fait le 19/11/2026 à la demande de Michaël
      (`DecisionMenuItems`) : dans le menu contextuel des vignettes (sur la sélection si la photo
      en fait partie) et dans celui de la photo ouverte, une rangée de cinq étoiles (palette du
      système, comme les étiquettes du Finder), Remove Rating, puis Pick, Reject et Remove Flag ;
      Remove Rating et Remove Flag seulement si une photo en a un, les drapeaux seulement là où la
      bibliothèque en a. Le menu Image garde ses sous-menus Rating et Flag, qui portent les
      touches (1 à 5, 0 pour Remove Rating, P, X, U).
      - Taille des étoiles : la palette dessine à sa propre taille, plus grande, un symbole
        donné par son nom ou dans un `Label`, et ignore police et `imageScale` ; elle garde la
        taille d'une `Image(nsImage:)` donnée seule (agrandie d'environ un cinquième) : symbole
        de 11 points, vu dans un menu ouvert par sonde. Ses étoiles sont toujours réparties sur
        toute la largeur du menu : sonde sur la palette avec titre, dans une `Section` et en
        `Picker` (`.pickerStyle(.palette)`), même répartition ; rien pour les serrer à gauche.
      - Sous-menu Rating : entrées en étoiles (« ★★★☆☆ »), à la demande de Michaël. Une
        `accessibilityLabel` sur la bascule n'atteint pas l'entrée de menu (sonde) : VoiceOver
        lit les caractères.
      - Essayé et abandonné le même jour : une rangée dessinée par l'appli, qui remplit les
        étoiles jusqu'à celle survolée, comme Photos (la palette encadre l'étoile survolée, et
        rien dans le SDK 27.2 ne change ça). SwiftUI ne met pas de vue à nous dans un menu :
        il fallait retrouver ses entrées par leur titre dans le menu AppKit, leur donner une
        `NSMenuItem.view`, surveiller tous les menus (`NSMenu.didAddItemNotification`…) et caler
        les étoiles sur des retraits mesurés sur macOS 27.2. Michaël a préféré revenir aux
        composants du système plutôt que de garder ce bricolage. Ce que les mesures ont appris,
        dans un menu vraiment ouvert (sonde : menu contextuel affiché une fraction de seconde,
        fenêtre à `alphaValue = 0`, cadres des vues des entrées relevés pendant le suivi ;
        `NSMenu.size` trompe) : les titres commencent à 14 points ; une entrée visible cochée
        décale tous les titres de 14 points ; dans un menu contextuel, une icône se place à 15
        points et décale son seul titre (33), alors que dans la barre de menus les entrées à
        icône ont en plus la colonne des coches sans rien de coché (icône à 27, titre à 47).
      - Remplacé le 3/12/2026, à la demande de Michaël (« On va en profiter pour revoir le menu
        contextuel pour le rating. On va faire un sous-menu avec les 5 entrées d'étoiles +
        retirer la note ») : la rangée de la palette laisse la place à un sous-menu Rating,
        les mêmes entrées que celui du menu Image (« ★★★☆☆ », cochée à la note en cours, puis
        Remove Rating, grisé sans note), sans les touches, comme Pick et Reject. Redonner la
        note en cours ne l'efface plus : c'est Remove Rating qui le fait, comme au clavier.
      - Icônes : depuis macOS 27, un menu masque les images de ses entrées
        (`NSMenuItem.preferredImageVisibility`, automatique par défaut) et SwiftUI n'a pas de
        réglage pour les montrer. Pick et Reject sont donc sans icône, comme le veut le système.
      Leçon : dans la colonne de détail, un `HStack` grille + colonne se cale sur la largeur
      idéale de la grille (une seule colonne de vignettes, le tout centré) tant que la grille
      n'a pas `frame(maxWidth: .infinity)` ; vu par une fenêtre sonde hors écran sur la source
      d'exemple, clic simulé compris. Non vérifié à l'écran : le chemin Photos (journal
      « Details of … : header read / original in iCloud … in … ms »). Reste : garder dans le
      catalogue l'EXIF lu à l'ouverture dans l'éditeur, pour l'afficher ensuite même quand
      l'original est reparti dans iCloud (et nourrir les filtres EXIF de Photos).
      Show in Finder, fait le 12/11/2026 à la demande de Michaël, pour les photos de dossier
      seulement : `LibrarySource.fileURL(for:)` (nil par défaut, donc pour Photos), entrée du
      menu contextuel des vignettes (toute la sélection, `NSWorkspace.activateFileViewerSelecting`)
      et bouton `ellipsis.circle` à côté du nom de fichier du panneau Info, en mosaïque et dans
      l'éditeur, qui ouvre un menu (place pour d'autres actions sur le fichier). Rendu vérifié
      par sonde hors écran, clair et sombre ; non vérifié à l'écran : l'ouverture du Finder
      depuis l'appli sandboxée. Puis File › Show in Finder (⇧⌘R, comme Musique et Xcode),
      valeur de focus `showInFinderAction` : sélection de la mosaïque ou photo ouverte ; les URL
      ne sont cherchées qu'au clic, pour ne pas résoudre une grande sélection à chaque mise à jour.
      Dossiers et sous-dossiers de la barre latérale, fait le 30/12/2026 à la demande de Michaël
      (« Reveal in finder ») : même libellé, Show in Finder, en tête de leur menu contextuel.
      Plantage le même jour que l'entrée des vignettes, trouvé par Michaël : clic sur un sous-dossier avec des photos
      sélectionnées, index hors limites à `source.assets[index]` dans la grille. Cause, établie
      par sonde hors écran (grille réelle, dossier de 62 photos, sous-dossier de 2, sélection) :
      chaque vignette appelait `source.fileURL(for:)`, qui lit `itemsByID`, propriété observée ;
      quand la liste rétrécit, SwiftUI recalcule ces vignettes seules, avec leur ancienne ligne,
      avant la grille. Corrigé par `LibrarySource.hasFileURLs`, constante de la source lue une
      fois par la grille. Leçon : dans le contenu d'un `ForEach` de la grille, ne lire de la
      source que `assets[index]`, rien d'autre qui soit observé.
      Localisation, fait le 6/11/2026 : carte MapKit (`LocationMap`) sous le bloc Info, en
      mosaïque et dans l'onglet Info de l'éditeur. D'abord figée avec un clic ouvrant Plans,
      puis, à la demande de Michaël le même jour : plus de clic vers Plans, déplacement et zoom
      (`interactionModes: [.pan, .zoom]`, nord toujours en haut), boutons de zoom
      (`MapZoomStepper`) et bouton de recentrage, actif une fois la carte déplacée
      (`MapCameraPosition.positionedByUser`). Position lue dans l'en-tête
      (`ImageMetadata.location`, dictionnaire GPS, 0°/0° écarté) pour les dossiers, et dans la
      base de Photos (`PHAsset.location`) pour Photos, donc sans original local. Le catalogue ne
      garde pas la position : `details(for:)` des dossiers relit l'en-tête à chaque clic
      (quelques ms) ; à y mettre le jour où l'on veut une carte de toute la photothèque ou un
      filtre par lieu. Première permission réseau de l'appli :
      `com.apple.security.network.client`, nécessaire aux tuiles de carte dans le bac à sable.
      Vérifié par fenêtre sonde hors écran sur la source d'exemple : carte de Paris rendue
      (version figée), puis configuration de la `MKMapView` sous-jacente (centre, zoom et
      déplacement actifs, rotation et inclinaison coupées, boutons de zoom). La sonde ne sait
      pas livrer de vrais gestes à MapKit ni capturer la carte interactive : glisser, zoom et
      recentrage restent à essayer à l'écran.
      Reste : nom du lieu (géocodage inverse).
      Définir / redéfinir la localisation, commencé le 18/11/2026 à la demande de Michaël :
      section Location du panneau Info (mosaïque, une photo ou une sélection jusqu'à 50, et
      onglet Info de l'éditeur). Edit (ou Assign… sans position, « Several locations » si la
      sélection en a plusieurs) ouvre un mode d'édition : champ de recherche système
      (`SearchField`, petite taille) dont les résultats viennent de `MKLocalSearch` (adresses et
      lieux, six au plus, la région de la photo en indice), flèches et Retour comme dans Add to
      Album ; clic sur la carte pour poser l'épingle (`MapReader` + `SpatialTapGesture`, actif
      seulement en édition, pour qu'un clic de consultation ne déplace pas la photo) ; épingle
      déplaçable (`Annotation` + `DragGesture`, position suivie par la translation depuis le
      point de l'épingle). La carte ne se recentre que sur une autre photo ou un lieu choisi
      dans la recherche (`LocationEditModel.focus`), pas sous le pointeur.
      Paquets : capacité `.location`, `LibrarySource.location(for:)` / `setLocation(_:for:)`,
      `LibraryAsset.location` (les vues suivent donc la position comme la date corrigée) ;
      dossiers : clé `location` du sidecar et colonnes `latitudeOverride` / `longitudeOverride`
      de `item` (migration v8, l'en-tête reste dans `latitude` / `longitude`, une position égale
      à celle de l'en-tête à un mètre près efface la correction) ; Photos :
      `PHAssetChangeRequest.location`. `MetadataEditing.setLocations`, une étape annulable
      « Assign Location », partage désormais son écriture générique avec les dates ;
      `LocationEditModel` dans EditorKit (recherche injectée, délai de 300 ms, jumeau JPEG
      inclus via `LibrarySource.withTwins`, aussi utilisé par Adjust Date & Time).
      Vérifié : 215 tests de LibraryKit et 87 d'EditorKit (sidecar, migration, source dossier,
      modèle : recherche, annulation, jumeau, sélection mixte), compilation de l'appli, et sonde
      hors écran du panneau (photo placée avec « Edit », sans position avec « Assign… »,
      sélection de deux lieux). Non vérifié, à essayer à l'écran : le mode d'édition lui-même
      (la sonde ne presse pas les boutons SwiftUI), le glisser de l'épingle (un `DragGesture`
      dans une `Annotation` pourrait aussi faire glisser la carte), le clic sur la carte et le
      double clic de zoom (qui pose aussi l'épingle), les résultats réels de `MKLocalSearch`,
      et l'écriture dans la vraie photothèque.
      Essai de Michaël le même jour (vidéo) : la carte, la recherche et le clic vont, mais le
      glisser de l'épingle « vibre et ne suit pas bien le curseur » ; sur les images, l'épingle
      traîne derrière le pointeur avec une image fantôme. Deux causes : la translation du
      `DragGesture` était lue dans le repère de l'épingle, qui bouge avec elle (rétroaction), et
      MapKit replace ses annotations une ou deux images en retard. Repris : translation lue en
      `.global` (repère fixe), épingle dessinée par SwiftUI au-dessus de la carte pendant le
      geste (calque `overlay`, `position`), l'annotation restant en place, invisible, pour garder
      le geste ; au lâcher, la position lâchée reste affichée jusqu'à ce que celle de la photo
      suive (une seconde au plus si l'écriture échoue). Non vérifié à l'écran.
      Puis, accordé par Michaël : position corrigée dans les exports, retrait et retour à la
      position du fichier, menus.
      - Correction à trois états (`LocationCorrection` dans ImageIOKit : un lieu, retirée, ou
        rien) : sidecar `"location": "none"`, colonne `locationRemoved` (migration v9 ; la v8
        était déjà appliquée chez Michaël). `setLocation(nil)` dit « sans position » même si
        l'en-tête en a une ; écrire ce que dit l'en-tête efface la correction, donc l'annulation
        (qui réécrit la position lue avant) retrouve exactement l'état d'avant.
        `LibrarySource.originalLocation(for:)` et capacité `.originalLocation` (dossiers ; pas
        Photos, dont PhotoKit ne donne pas la position d'origine).
      - Exports : `ExportInput.location`, comparée à l'en-tête comme la date
        (`LocationCorrection.between`) ; `ImageMetadataWriter.applying` remplace le bloc GPS par
        latitude et longitude seules (l'altitude était celle de l'autre lieu) ou le retire.
        « Remove location » de l'export retire aussi une position corrigée.
      - `MetadataEditing.removeLocations` / `revertLocations` (« Remove Location », « Revert to
        Original Location », jumeau JPEG compris) ; menu ⋯ dans l'en-tête de la section ; menu
        Image › Location (Assign Location…, Remove Location, Revert to Original Location, valeur
        de focus `locationAction`) ; sous-menu Location du menu contextuel des vignettes (sans
        lire les photos, le menu étant construit pour chaque vignette : les éléments ne font
        rien aux photos qu'ils ne concernent pas). Assign Location… sélectionne les photos,
        montre l'inspecteur (onglet Info dans l'éditeur) et passe par `LocationEditRequest`,
        que la section prend quand elle montre ces photos ; le champ de recherche se fait
        défiler en vue avec la carte (`scrollToVisible`), la section étant souvent sous le pli.
      Vérifié : 215 tests de LibraryKit, 88 d'EditorKit, 97 de RenderEngine, 10 d'ImageIOKit,
      compilation de l'appli, sonde du panneau (menu ⋯ à côté d'Edit). Non vérifié : tout ce
      qui passe par les menus et les gestes, et le défilement vers la section.
      Essai de Michaël après correction : glisser et menus vont. Il trouvait le bouton « Done »
      peu visible, et craignait qu'on déplace l'épingle sans valider ; en fait chaque changement
      est écrit aussitôt, le bouton ne fait que sortir du mode. Écartés : une phrase sous la
      carte (trop d'éléments, selon Michaël) et une validation explicite (un état non enregistré
      à gérer). Retenu, sur son idée : « Edit » / « Done » remplacés par un bouton-bascule crayon
      (`Toggle` en `.toggleStyle(.button)`, style `.accessoryBar`, forme `.circle`), enfoncé
      dans un rond gris pendant l'édition, comme le bouton d'annotation d'Aperçu ; libellé et
      infobulle changent avec l'état. Rendu vérifié par sonde, clair et sombre : le style
      `.borderless` ne montrait l'état que par la teinte de l'accent (grise dans l'appli, donc
      invisible), le style par défaut en cercle ne le montrait pas du tout. Puis, le crayon
      faisant « quasiment juste un trait » (Michaël), symbole `mappin.and.ellipse` (une épingle
      posée), choisi parmi six comparés par sonde ; `square.and.pencil` était l'autre candidat.
      Reste : suggestions au fil de la frappe (`MKLocalSearchCompleter`) si `MKLocalSearch`
      déçoit ; Location dans le menu contextuel du canevas de l'éditeur.
      Puis Copy Location / Paste Location, demandé par Michaël le 02/12/2026 (« ça permet de
      coller sur plusieurs photos par exemple ») : presse-papiers de session `LocationClipboard`
      (EditorKit), à part du presse-papiers système comme `AdjustmentsClipboard` ;
      `MetadataEditing.assignLocation` (jumeau JPEG compris, photos déjà sur place laissées,
      désormais aussi utilisé par `LocationEditModel.assign`), `sharedLocation`, `copyLocation`,
      `pasteLocation` (une étape « Paste Location »). Menu Image › Location (copie active quand
      les photos montrées partagent un lieu, collage quand un lieu est copié), sous-menu Location
      des vignettes (copié depuis la vignette cliquée, comme Copy Adjustments, collé sur la
      sélection, « Paste Location to N Photos »), menu ⋯ de la section Location (copie offerte
      même pour une source qui ne stocke pas de lieu). Sans raccourci clavier.
      Vérifié : 133 tests d'EditorKit (dont 2 nouveaux), compilation de l'appli. Non vérifié à
      l'écran : les menus.
      Puis, à la demande de Michaël le même jour, le presse-papiers système : Copy Location écrit
      des degrés décimaux (« 48.858400, 2.294500 »), Paste Location lit des coordonnées venues
      d'ailleurs (`CoordinateText` : degrés décimaux avec ou sans N/S/E/O, degrés-minutes-secondes,
      liens Apple Plans `ll`/`coordinate`/`q`, Google Maps `@lat,lon`/`query`, `geo:` ; le texte
      entier doit être une position, pour qu'une phrase à deux nombres ne passe pas pour un lieu ;
      les liens courts maps.apple/p/… ne disent pas la position, non lus). Leçon : depuis
      macOS 15.4, lire par programme le presse-papiers général peut demander la permission de
      l'utilisateur, sauf quand il colle. Donc rien n'est lu pour activer le menu : `canPaste`
      dit seulement que le presse-papiers contient du texte (ses types, revus à l'activation de
      l'appli et à l'ouverture d'un menu, `changeCount` évitant de refaire le travail), et le
      texte n'est lu qu'au clic sur Paste Location (`LocationPasteError` s'il ne contient pas de
      lieu) ; un lieu copié dans Qaama se colle sans relire le presse-papiers.
      Vérifié : 139 tests d'EditorKit, compilation. Non vérifié : qu'un clic sur un élément de menu
      à nous compte pour macOS comme un collage de l'utilisateur (sinon l'alerte paraît une fois
      par collage depuis une autre appli) ; à essayer à l'écran.
      Puis, demandé par Michaël : le sous-menu Location dans le menu contextuel de la photo
      ouverte dans l'éditeur (le « reste » noté plus haut), mêmes items que Image › Location
      (`LocationMenuItems`, partagé par les deux ; la grille garde le sien, construit sans lire
      les photos). Vérifié : compilation. Non vérifié à l'écran.
- [ ] Carte de la bibliothèque, façon Apple Photos : les photos là où elles ont été prises,
      regroupées et dégroupées au zoom. Demandé par Michaël le 13/11/2026, qui a validé
      l'emplacement (mode Grille / Carte de la source courante, pas une entrée à part dans la
      barre latérale), une carte par source en gardant en tête une fusion possible de Photos
      et des dossiers, et l'ordre en trois étapes.
      - [x] Étape 1, preuve de faisabilité (13/11/2026). Position dans l'index Photos :
            `PHAsset.location` lue dans la passe de `PhotosIndexer` (`PhotosAssetReading.location`),
            colonnes `latitude` / `longitude` de `photosAsset` (migration v6, qui vide l'index :
            il se reconstruit au prochain lancement), `PhotosIndexStore.locatedAssets()`.
            Regroupement en Swift pur dans LibraryKit (`PhotoMapIndex`), pas le clustering de
            MapKit, qui aurait reçu 74 000 annotations : positions projetées une fois en Web
            Mercator sur une grille 2³² × 2³², triées le long d'une courbe en Z (bits de x et y
            entrelacés) ; les photos d'un carré de n'importe quelle subdivision en puissances de
            deux sont alors voisines dans le tableau, et regrouper à un niveau est un seul
            parcours qui compare les bits de tête, sans dictionnaire ni allocation par photo.
            Les carrés sont liés au monde, pas à la vue : déplacer la carte ne regroupe rien.
            Chaque groupe : nombre, barycentre, photo la plus récente, étendue, plage de ses
            photos dans le tableau. Mesuré sur 74 000 points (400 lieux en Europe) : index
            construit en 188 ms en Debug (8 ms en Release), un regroupement en 2 ms en Debug
            (0,2 ms en Release) tant qu'il rend quelques centaines de groupes, 5 à 15 ms en
            Debug s'il en rend des dizaines de milliers (cas qu'un écran ne montre pas). Bien
            sous une image : pas besoin d'une cible compilée en `-O`.
            Leçon : dans une migration GRDB les clés étrangères sont coupées, la suppression
            en cascade ne joue pas ; vider `photosAsset` sans vider `photosAssetKeyword` faisait
            échouer la migration (trouvé par le test de migration).
      - [x] Étape 2, MVP pour Photos (13/11/2026). Côté paquet : `LibrarySource.hasPlaces`,
            `locatedAssets()` (positions des photos du listage courant) et `placesVersion` ;
            `PhotoMapModel` (observable, sans MapKit : la vue lui donne la région montrée et
            la largeur du monde en points, il rend les groupes et leurs vignettes, et ne les
            réaffecte que s'ils changent) ; `LibraryQuery.onlyAssetIDs`, portée comme `folderPath`, qui restreint
            le listage aux photos d'un groupe (`PhotosFetchPredicate` la combine aux autres
            listes d'identifiants). Côté appli : sélecteur segmenté Grille / Carte dans la barre
            d'outils (`LibraryDisplayPicker`, préférence `libraryDisplay`) et View › as Grid /
            as Map ; `PhotoMapView` (`Map` SwiftUI, une `Annotation` par groupe) ;
            `PhotoClusterMarker` (vignette de 64 points, nombre en bas à gauche, `Equatable`).
            Clic : sélectionne les photos du groupe, comme dans la mosaïque (le panneau Info et
            le menu Image agissent dessus) ; double clic : la mosaïque liste le groupe, bouton
            Retour vers la carte là où elle était. La carte suit la recherche et les filtres ;
            le sous-titre dit combien de photos listées ont une position. Fonctionne aussi dans
            un album.
            Écart avec ce qui était annoncé (clic = ouvrir, double clic = zoomer) : repris la
            convention de la mosaïque, qui laisse le clic immédiat ; le zoom reste aux gestes
            de la carte et aux boutons.
            Vérifié : 154 tests de LibraryKit (index, migration, regroupement, modèle,
            prédicat), compilation de l'appli, et sonde hors écran sur la source d'exemple
            (barre d'outils, cinq groupes cadrés, aller-retour carte → groupe → carte). La
            sonde ne capture pas le fond de carte (Metal) ni ne livre de gestes : glisser,
            zoom, clic et double clic sur un groupe restent à essayer à l'écran, ainsi que
            tout ce qui touche la vraie photothèque (durée de la réindexation, nombre de photos
            placées, durée de `locatedAssets()` : voir les journaux `PhotosIndexer`,
            `PhotosLibrarySource` « Places » et `PhotoMapModel`).
            Limites connues : la carte ne se remplit qu'à la fin de la réindexation (bandeau
            pendant ce temps) ; deux groupes de carrés voisins peuvent se chevaucher (comme
            chez Apple) ; pas de regroupement à travers l'antiméridien ; ouvrir un groupe de
            dizaines de milliers de photos passe par une liste d'identifiants que PhotoKit met
            100 à 200 ms à traiter, sur le fil principal ; revenir de la mosaïque à la carte
            perd le défilement de la mosaïque, et inversement ; chaque passe d'index qui lit
            des photos recharge la carte, même si aucune position n'a changé.
            Clignotement au zoom, signalé par Michaël à l'essai le 13/11/2026 (« un tout petit
            moment où aucune vignette n'est affichée ») et corrigé le même jour. Deux causes,
            vues dans la sonde en pilotant la `MKMapView` par `setRegion` et en comptant les
            vues d'annotation à chaque tour de boucle : (1) chaque marqueur chargeait sa
            vignette lui-même, donc repartait vide ; (2) l'identité des groupes était leur
            carré, qui change à chaque niveau : la carte retirait toutes les annotations puis
            ajoutait les nouvelles un instant plus tard (état « 0 marqueur » observé). Corrigé
            par : (1) `PhotoMapModel` charge les vignettes (`cover(of:)`) et garde les groupes
            affichés tant que celles des nouveaux ne sont pas là, 300 ms au plus (`patience`,
            compté depuis le premier retard, pas repoussé par les mouvements suivants) ; les
            vignettes déjà vues restent en cache (400 au plus), revenir en arrière est
            immédiat ; (2) `PhotoCluster.id` est la photo de couverture : la plus récente d'une
            fusion est celle d'un des groupes fusionnés, et un des morceaux d'une scission
            garde celle du groupe, donc ce marqueur-là est déplacé au lieu d'être recréé. La
            sélection, elle, reste repérée par le carré (`cell`). Sonde après correction :
            5 → 2 groupes au dézoom et 2 → 5 au zoom sans état vide, vignettes présentes à
            chaque instant. Reste hors de portée de la sonde : l'allure sous un vrai pincement
            et avec les vignettes de PhotoKit.
      - [x] Étape 3a, dossiers (13/11/2026, demandé par Michaël après l'essai de l'étape 2).
            Colonnes `latitude` / `longitude` de `item` (migration v7), remplies par
            `MetadataIndexer` avec le reste de l'en-tête ; la migration remet `metadataRead` à
            nul, donc les en-têtes déjà lus sont relus en arrière-plan à la prochaine ouverture
            de chaque dossier (dimensions, dates et décisions restent en place entre-temps).
            `FolderLibrarySource` : `hasPlaces`, `locatedAssets()` tiré des éléments déjà en
            mémoire, `placesVersion` qui n'avance que si les positions du listage changent
            (la carte se remplit donc lot par lot pendant la lecture des en-têtes). Le groupe
            choisi sur la carte (`onlyAssetIDs`) n'entre pas dans le SQL du catalogue, une
            liste d'identifiants pouvant être longue : la source le découpe dans ce que le
            catalogue a déjà livré, sans relancer l'observation, et garde tous les éléments
            pour retrouver la vignette d'une photo hors du groupe. Vaut aussi pour un
            sous-dossier (`folderPath`). La carte cadre toutes les photos tant que
            l'utilisateur ne l'a pas déplacée (`userMovedMap`), et non plus une seule fois :
            un dossier en cours de lecture apporte ses photos par lots.
            Vérifié par tests (migration, source sur un dossier de JPEG géolocalisés générés,
            modèle de carte branché dessus). Non vérifié à l'écran. Limite : pendant la
            relecture des en-têtes, la carte d'un dossier dit « No Photos on the Map » jusqu'au
            premier lot placé (les dossiers n'exposent pas de progression d'indexation).
      - [x] Satellite (13/11/2026, demandé par Michaël) : préférence `libraryMapStyle`
            (`LibraryMapStyle`), bouton bascule dans la barre d'outils quand la carte est
            affichée (`SatelliteToggle`, à la place du bouton de forme des vignettes, sur le
            même modèle) et View › Standard Map / Satellite. Le satellite est le style hybride
            de MapKit : noms de lieux et routes par-dessus l'imagerie, sans quoi on ne sait
            plus où est un groupe. Plutôt qu'un troisième segment « Satellite » dans le
            sélecteur comme chez Apple : Grille / Carte dit ce qu'on regarde, le style dit
            comment la carte est dessinée, et la barre d'outils de la mosaïque est déjà pleine.
            Vérifié par sonde : bouton présent, `MKMapView` en configuration hybride. Le rendu
            de l'imagerie reste à voir à l'écran.
      - [x] Retour sur une bibliothèque (13/11/2026). Signalé par Michaël : en passant des
            dossiers à Photos en mode carte, la carte montrait la France vide pendant le
            chargement, puis sautait sur le monde entier. Deux causes : le modèle de carte
            vivait dans l'état de `LibraryContentView`, recréé à chaque changement dans la
            barre latérale, donc tout était relu ; et la `Map` s'affichait avant la lecture des
            positions, sur la région par défaut du système (le pays de l'utilisateur). Corrigé
            par `PhotoMapModels`, tenu par la fenêtre (`MainWindowView`) : un modèle par
            bibliothèque, gardé tant qu'elle vit, donc photos, vignettes, lieu et zoom sont
            retrouvés tels quels ; et par `PhotoMapView`, qui n'affiche la carte
            (`PhotoMapCanvas`) qu'une fois les positions lues, déjà cadrée, avec un indicateur
            d'attente d'ici là. Sonde avec deux bibliothèques : première ouverture directement
            cadrée sur les photos, retour sur la première carte au lieu et au zoom laissés, sans
            passage par un état sans carte. Coût : chaque bibliothèque vue en carte garde son
            index et jusqu'à 400 vignettes (26 Mo au plus) pour la durée de la fenêtre.
      - [x] View › Zoom In / Zoom Out sur la carte (13/11/2026) : valeur de focus
            `mapZoomAction` posée par `PhotoMapCanvas`, prioritaire sur la mosaïque et après le
            canevas de l'éditeur ; double ou divise par deux ce que la carte montre, autour du
            même centre, et compte comme un déplacement de l'utilisateur (plus de recadrage
            automatique). Compilé, non vérifié à l'écran : la sonde n'a pas le menu de l'appli.
      - [x] Nom du lieu dans le panneau Info (13/11/2026, accord de Michaël après évaluation).
            `PlaceNames` (LibraryKit, sans MapKit) : une question par lieu, la position arrondie
            au millième de degré (une centaine de mètres) servant de clé de cache et étant ce
            qui est envoyé ; une recherche en cours est partagée, un échec (réseau, débit) est
            redemandé, un lieu sans nom est retenu. La recherche elle-même est injectée :
            `PlaceNames.apple` (appli) passe par `MKReverseGeocodingRequest` (`CLGeocoder`
            est déprécié depuis macOS 26) et compose « ville, pays » (`cityName`,
            `regionName`, à défaut le nom rendu : un océan, un massif). Essai sur des lieux
            publics : « Paris » + « France », « Étretat » + « France », « Courmayeur » +
            « Italy », « North Atlantic Ocean ». `LocationSection` remplace la section des
            deux panneaux Info : le nom est le pied de section, la carte ne bouge donc pas
            quand il arrive. Vérifié par tests et par sonde (« Étretat, France » sous la carte).
            Cache en mémoire seulement, le temps d'une session. Pas fait, et pas simple : nommer
            les groupes de la carte ou chercher par lieu, qui demanderaient un index des lieux
            construit lentement, Apple limitant le débit des requêtes.
      - [x] Bibliothèque fusionnée « All Photos », premier temps (13/11/2026 ; réduite le
            même jour à la carte de tout, voir plus bas). Décidé avec
            Michaël : une entrée « All Photos » en tête de la barre latérale, les sections
            « Apple Photos » et « Folders » inchangées dessous, et une bibliothèque complète
            (mosaïque et carte) plutôt qu'une carte seule, qui aurait été une impasse dès
            qu'on ouvre un groupe mêlant les deux origines.
            `CombinedLibrarySource` ne tient aucune photo : chaque membre liste les siennes sous
            la même requête, leurs listages sont tissés par date (`ListingMerge` : fusion de
            listes triées, hors du fil principal, qui donne pour chaque rang la ligne de quel
            membre, l'inverse, et les mois), et tout ce qu'on demande sur une photo va au
            membre qui la tient. Les identifiants restent ceux des membres : une photo est la
            même ici et dans sa bibliothèque. Les vues ne changent pas, elles ne voient qu'une
            `any LibrarySource` ; la carte, le panneau Info, l'éditeur et l'annulation suivent
            sans code particulier.
            Les membres sont des instances propres à « All Photos », puisqu'elle règle leur
            requête : un second `PhotosLibrarySource` sur le même index, et pour chaque dossier
            une seconde vue qui suit le catalogue sans analyser (`scans: false`) ; ouvrir « All
            Photos » lance l'analyse des dossiers par leur source habituelle (`prepare`).
            Filtrer « All Photos » ne touche donc pas à ce que montrent Photos et les dossiers.
            Nouveau dans `LibrarySource` : `listingDates()`, la date par laquelle chaque ligne
            est listée. Photos les lit hors du fil principal et les garde tant que le listage
            ne gagne, ne perd ni ne déplace de photo (Photos signale des changements toutes
            les une à deux secondes pendant ses analyses) ; les dossiers les ont en mémoire, et
            rendent nul pour une photo sans date de prise de vue, listée en dernier.
            Limites de ce premier temps : seuls les tris par date (prise de vue, modification)
            sont proposés, les listages triés par note ou par nom ne se tissant pas ; seules
            les capacités communes sont offertes, donc ni drapeaux (dossiers seulement), ni
            favoris, ni albums, ni Show in Finder dans « All Photos » ; chaque changement d'un
            membre retisse tout (dates en cache, donc quelques dizaines de ms hors du fil
            principal, mais la mosaïque est redessinée). La première ouverture attend la
            lecture des dates de Photos (une à deux secondes pour 74 000 photos, à mesurer :
            journaux `PhotosLibrarySource` « Listing dates » et `CombinedLibrarySource`).
            Vérifié : tests du tissage, de la source combinée (ordre, filtres, décisions,
            retouches, carte, membres qui changent, dossier et sa seconde vue sur un catalogue
            partagé), sonde sur deux bibliothèques d'exemple (barre latérale, mosaïque de 50
            photos tissées avec ses mois, carte de 5 groupes mêlant les deux). Non vérifié :
            tout ce qui touche la vraie photothèque et de vrais dossiers.
      - [x] Plantage à l'ouverture d'un sous-dossier (13/11/2026, signalé par Michaël). Rapport
            de crash : `assets[index]` hors limites dans le `ForEach` de la mosaïque
            (`ForEachChild.updateValue`). Reproduit par sonde sur un dossier de 40 PNG datés
            sur plusieurs mois dont 3 dans un sous-dossier, que le dossier soit déjà à l'écran
            ou listé d'avance ; pas avec des photos toutes du même mois, ce qui explique que
            l'essai du 12/11 (62 photos, sous-dossier de 2) ne l'ait pas vu. Rejoué sur le
            code d'avant cette session (commit 857f1c7) : le plantage y est déjà, depuis la
            navigation par mois. Cause : une cellule ne lit que `assets[index]`, mais elle peut
            être recalculée avant les sections de mois qui la portent quand le listage
            rétrécit ; elle demande alors une ligne qui n'existe plus. Corrigé par une
            vérification des bornes dans la cellule (leçon ajoutée à AGENTS.md). Sonde après
            correction : les quatre scénarios passent.
      - [x] Lenteur causée par cette vérification, signalée par Michaël le 17/11/2026 (photothèque
            Photos : sélection d'une photo affichée au moins 1 s après le clic, repli de la barre
            latérale en 3 à 4 s). Cause : le `if` nu dans le `ForEach` fait de chaque rangée
            zéro ou une vue ; la grille paresseuse ne sait alors plus où est une rangée sans
            construire toutes celles au-dessus, et le refaisait à chaque mise à jour, d'autant
            plus cher qu'on est loin dans la photothèque (et chaque rangée construite demande
            sa photo à PhotoKit). Corrigé en mettant la vérification dans un `ZStack` : une
            rangée, une vue (leçon ajoutée à AGENTS.md).
            - Mesures (sonde, Debug, 74 000 photos factices sur 237 mois, grille au milieu) :
              sélection d'une photo 124 ms avant, 13 ms après (12 ms en haut de la grille dans
              les deux cas) ; un pas de changement de largeur 60 à 500 ms avant, 7 à 42 ms
              après ; repli de la barre latérale dans la vraie `LibraryContentView` : un tour de
              boucle bloqué 3 643 ms avant, 66 à 211 ms cumulés après (pire tour 76 ms).
            - Effet de bord découvert : avec le `if` nu, `scrollTo(id:)` n'amenait pas la grille
              à une rangée lointaine dans cette photothèque (elle restait en haut) ; le retour à
              sa place (bouton Back) n'y aurait donc pas marché.
            - Au repos l'app ne consomme rien (échantillon du fil principal). Lecture des albums
              d'une photo, relevée dans les journaux de Michaël : 70 à 312 ms, hors acteur
              principal.
            - Confirmé par Michaël le 17/11/2026 (« beaucoup mieux »). Reste : le journal signale
              « OnScrollGeometryChange tried to update multiple times per frame » (3 fois en
              12 min), non traité.
      - [x] Grille qui se décale au repli de la barre latérale, signalé par Michaël le
            17/11/2026 : en la cachant, des photos plus anciennes s'affichaient ; en la
            remontrant, on revenait aux premières. Cause : plus ou moins de colonnes font
            d'autres rangées, et le défilement gardait le même décalage en points. La grille
            garde maintenant en place la première vignette entièrement visible d'avant le
            changement de largeur (`GridViewport.update`, même repérage que `GridPlace`), pour
            toute la durée du redimensionnement.
            - Trois façons essayées (sonde, 74 000 photos, grille au milieu, cumul des tours de
              plus de 20 ms par repli) : réaligner à chaque image de l'animation, exact mais
              250 à 390 ms (autant que la mise en page elle-même) ; réaligner une seule fois au
              début, 100 ms mais la place est perdue au changement de colonnes suivant
              (SwiftUI ne tient pas une rangée par son identifiant quand la largeur change) ;
              réaligner quand la hauteur du contenu change, c'est-à-dire quand les rangées
              sont refaites : exact (159,5 pt avant, 159,5 après élargissement, rétrécissement
              et retour) pour 60 à 120 ms à l'affichage de la barre et 180 à 310 ms au repli.
              Retenu.
            - La place est lue quand les cellules ont rapporté leurs cadres
              (`updateVisibleRows`), pas au rapport de géométrie du défilement, qui a une image
              de retard : lue là, elle était décalée d'un cran de molette (80 pt).
            - Dans la sonde, un défilement fait sur la `NSClipView` après un `scrollTo(id:)` est
              refusé, alors que la molette (`scrollWheel(with:)`) passe : tester le défilement
              par la molette.
            - Animation de la barre latérale encore « un peu lente » (Michaël) : le profil
              (`sample`) montre que le temps est dans la mise en page de la grille paresseuse à
              chaque image (`LazySubviewPlacements`, parcours des 237 sections), pire tour 60 à
              110 ms en Debug. Pistes non faites : figer la largeur de la grille pendant
              l'animation et la refaire une fois à la fin ; ne garder dans la grille que les
              mois proches de ce qui est affiché.
            - Largeur de la grille figée pendant l'animation, fait le 17/11/2026 (choix de
              Michaël après essai de la version Release) : `SettledWidth` autour de la grille,
              `GridWidthSettler`. Au repos la grille est épinglée à la largeur offerte ; quand
              celle-ci change, la grille garde la sienne, contre le bord qui ne bouge pas, et
              prend la nouvelle une seule fois, 100 ms après le dernier changement. Une fenêtre
              redimensionnée à la main n'attend pas (la grille suit en direct, épingle levée
              entre `willStartLiveResize` et `didEndLiveResize`).
              - Mesure (sonde, 74 000 photos, repli par `toggleSidebar`, tours de plus de
                20 ms) : avant, 6 à 9 tours lents de 21 à 157 ms répartis sur l'animation ;
                après, aucun pendant les 250 ms de l'animation, puis un ou deux à la fin (30 à
                60 ms) pour refaire les rangées. Les mêmes dates restent à l'écran.
              - Essais écartés. (1) Déclencher par `onChange(of: columnVisibility)` : par le
                menu système, la liaison ne change qu'à la fin de l'animation (tracé dans la
                sonde), trop tard. (2) Une `Layout` sur mesure qui décide de la largeur
                pendant la mise en page, puis un `GeometryReader`, puis une surcouche
                (`overlay`) : la vue de défilement y perd l'estompage sous la barre d'outils,
                les photos passent nettes sous le titre (couleur moyenne sous la barre 92/143/103
                au lieu de 217/226/219) ; `scrollEdgeEffectStyle` ne le rétablit pas, et
                `frame(minWidth: 0, maxWidth: .infinity)` le casse aussi. Seuls les cadres
                `frame(width:)` et `frame(maxWidth:)` le gardent. (3) Un cadre à maximum seul
                s'élargit avec une grille épinglée plus large que la place offerte : le
                rétrécissement n'était jamais vu. D'où le cadre de largeur nulle autour de la
                grille épinglée, qui la sort du calcul de largeur sans la rogner.
              - Retour de Michaël le même jour : très rapide, mais au repli une grande zone
                blanche là où était la barre latérale, puis la mosaïque qui s'y place d'un coup.
                Corrigé selon sa première idée, placer la mosaïque d'abord : quand la largeur
                grandit, la grille prend dès la première image la largeur qu'elle aura (sa
                largeur plus la place que la barre latérale occupait depuis le bord de la
                fenêtre, ou la largeur de l'inspecteur), sous la colonne, qui découvre en
                glissant des photos déjà en place. Quand la largeur diminue, rien ne change :
                la colonne recouvre une grille qui remplit encore sa place, refaite à la fin.
                Pas de prédiction bouton de souris enfoncé (bord tiré à la main). Mesure
                (sonde) : au repli, un tour de 80 à 98 ms à la première image, plus rien
                pendant l'animation, et pas de seconde mise en page à la fin (la largeur
                prédite est la bonne). Autres idées de Michaël non faites : animer le
                déplacement des vignettes, supprimer l'animation de la barre latérale.
              - Limites : la première image d'un maintien peut garder l'autre bord (le bord
                qui bouge n'est connu qu'après la mise en page) ; quand le changement n'est pas
                animé, les rangées sont refaites 100 à 150 ms après. Non vérifié à l'écran :
                le bouton de la barre d'outils dans l'app (animé ou non), l'inspecteur, le
                redimensionnement de la fenêtre à la main, le bord de la barre latérale tiré.
            - Mesure en Release (même sonde, 17/11/2026) : le repli ne change pas (226 à 330 ms
              cumulés au repli, 92 à 117 ms à l'affichage, pire tour 69 à 107 ms, comme en
              Debug) : le temps est dans SwiftUI, déjà optimisé, pas dans notre code. La
              sélection d'une photo passe de 13 ms à 5 à 9 ms. La compilation n'est donc pas un
              levier pour l'animation.
      - [x] Mesures sur la photothèque de Michaël (journaux du 13/11/2026, 74 051 photos, un
            dossier de 25 fichiers) : premier listage de Photos 1 304 ms, le second (membre
            d'« All Photos ») 103 ms ; dates du listage 1 300 ms, lues deux fois en même temps
            par deux tissages ; tissage de 74 075 photos 1 361 ms, lecture des dates comprise ;
            positions pour la carte 1 480 ms (47 601 photos placées), presque tout dans
            l'énumération des identifiants par PhotoKit ; index de la carte 120 ms.
            Corrigé dans la foulée : une lecture des dates en cours est partagée
            (`listingDatesReading`) ; les positions de la photothèque entière sans filtre
            viennent de l'index seul, moins les jumeaux JPEG masqués, sans énumérer le listage.
            À remesurer à l'écran.
      - [x] « All Photos » réduite à la carte de tout (13/11/2026). Question de Michaël après
            essai : la pertinence d'une mosaïque fusionnée, vu qu'elle n'offre que les
            capacités communes et vu son coût. Décision, sur ma recommandation : on garde la
            carte fusionnée, qui était le besoin de départ, et on abandonne la mosaïque de
            tout. Raisons : Photos et les dossiers n'ont pas les mêmes fonctions (drapeaux d'un
            côté ; favoris et albums de l'autre), donc la mosaïque commune est toujours en
            retrait de chacune, et chaque fonction à venir aurait dû être pensée pour le cas
            mixte ; elle coûtait la lecture des dates de toute la photothèque à chaque
            ouverture et à chaque changement (1,3 s mesurés). Le nombre de photos des dossiers
            n'entre pas dans le raisonnement : le dossier de Michaël n'était qu'un essai.
            Ce qui change : l'entrée s'appelle « Map » (`LibrarySelection.map`,
            `MapLibraryView`, `LibraryCatalog.everywhere`) et montre toujours la carte, sans
            sélecteur Grille / Carte (`LibraryContentView.showsOnlyMap`).
            `CombinedLibrarySource` ne liste rien tant qu'aucun groupe n'est ouvert : pas de
            lecture de dates, pas de tissage ; le double clic sur un groupe tisse les seules
            photos du groupe (quelques ms). Tout le reste du travail du premier temps sert tel
            quel : membres propres, tissage, routage par photo, carte commune. View › Map Style
            est actif dès qu'une carte est à l'écran (elle le dit par son action de zoom).
            Vérifié : 182 tests de LibraryKit, sonde (carte de 25 photos de deux bibliothèques
            d'exemple, groupe de 5 ouvert en mosaïque avec ses mois et le bouton de retour,
            retour à la carte). Limite : dans la mosaïque d'un groupe, seules les capacités
            communes sont offertes, donc ni drapeaux, ni favoris, ni albums, ni Show in Finder.
      - [x] Carte sous la barre d'outils (13/11/2026, remarque de Michaël sur capture : « le
            panneau de droite apparaît un peu bizarrement »). La `Map` s'étendait sous la barre
            d'outils (mesuré par sonde : de 0 à 800 dans une fenêtre de 800), ce que la colonne
            Info, faite à la main dans un `HStack`, ne fait pas : barre aux couleurs de la carte
            d'un côté, de la fenêtre de l'autre, champ de recherche à cheval. Corrigé par un
            filet au-dessus de la carte, qui la tient sous la barre comme les photos de la
            mosaïque (mesuré après : de 0 à 747). Elle passe toujours sous la barre latérale,
            qui est en verre.
      - [x] Inspecteur système (`.inspector(isPresented:)`) à la place de la colonne faite à la
            main, essayé puis gardé le 16/11/2026 (question de Michaël : le panneau de droite
            devrait-il avoir le design de celui de gauche ? Oui : barre latérale et inspecteur
            sont la même couche flottante dans les recommandations d'Apple). Converti pour la
            mosaïque, la carte et l'éditeur ensemble, pour que le panneau ne change pas de
            nature quand on ouvre une photo ; largeur fixe de 280 points
            (`inspectorColumnWidth`), même réglage d'affichage qu'avant.
            Carte : le filet qui la tenait sous la barre d'outils est retiré, elle repasse sous
            la barre, la barre latérale et l'inspecteur (sonde : 0 à 1358 en largeur, 0 à 800
            en hauteur). Mesuré : la région que MapKit annonce et la taille que SwiftUI donne
            sont celles de la zone que rien ne couvre (878 points de large pour une carte de
            1358), donc le calcul du zoom reste juste ; les groupes situés sous les panneaux
            sont demandés en plus (marge élargie de ce que les panneaux couvrent).
            Éditeur : l'inspecteur est posé sur le canevas seul, la barre du bas garde toute la
            largeur (posé sur l'ensemble, elle perdait 280 points et tronquait ses boutons).
            Masqué, il reste vivant : les 214 vues du formulaire sont les mêmes avant, pendant
            et après (comparaison d'identités), donc pas de reconstruction de 150 ms au retour.
            Leçon de sonde : un inspecteur système ne se replie pas dans une fenêtre hors
            écran ; il faut la poser sur un écran, à 1 % d'opacité et sourde à la souris.
            Bascules à état (16/11/2026, demande de Michaël après essai de l'inspecteur : que
            le bouton du panneau affiche son état, et celui de la barre latérale aussi). Les
            recommandations d'Apple (page Toggles, relue) : hors d'une liste, un bouton qui se
            comporte en bascule, aux états visiblement différents. `ColumnVisibilityToggle`
            (`Toggle` en style bouton, composant système déjà utilisé pour la forme des
            vignettes et le satellite) sert aux deux côtés : `InspectorVisibilityToggle` et
            `SidebarVisibilityToggle`. Pour la barre latérale, le bouton du système, qui ne
            montre pas d'état, est retiré (`.toolbar(removing: .sidebarToggle)`) et le nôtre
            suit `columnVisibility` ; View › Show / Hide Sidebar continue de marcher.
            Essais de placement, par sonde : avec un espace fixe entre Add Folder et la
            bascule, celle-ci partait dans le menu de débordement une fois la barre latérale
            masquée (plus moyen de la rouvrir d'un clic) ; en élément de navigation, elle
            restait visible mais sortait de l'en-tête de la barre latérale. Retenu : espace
            flexible puis Add Folder et la bascule, au bord droit de l'en-tête comme le bouton
            du système, tous deux visibles barre masquée ; le système les réunit dans une même
            capsule. Vérifié par sonde en changeant l'état (volets repliés, infobulles « Show
            the… », bascule de l'inspecteur surlignée quand il est montré) ; le clic lui-même
            n'a pas pu être simulé.
            Couleur d'accent (16/11/2026). À l'écran, Michaël trouve les deux bascules et la
            sélection « un peu trop bleu » pour un logiciel de photo, et montre Pages, où
            l'état des boutons d'inspecteur est un gris neutre. Les recommandations d'Apple
            (page Color, relue) : une appli peut fixer sa couleur d'accent, appliquée aux
            boutons, à la sélection et aux icônes de barre latérale tant que le réglage du
            système est « Multicolore » (c'est le cas chez Michaël : aucune clé
            `AppleAccentColor`), et remplacée par le choix de l'utilisateur sinon. Fait :
            `AccentColor` dans un catalogue de ressources (`Qaama/Resources/Assets.xcassets`),
            le gris système (142, 142, 147 en clair ; 152, 152, 157 en sombre), proche de
            l'accent Graphite de macOS ; `NSAccentColorName` dans l'Info.plist. Vérifié dans le
            paquet compilé (clé présente, couleur dans `Assets.car`). Pas vu : les captures de
            la sonde dessinent tout en gris, appli inactive, même en lui faisant croire qu'elle
            est active ; `.tint` sur une bascule de barre d'outils et `ControlGroup` n'y
            montraient donc rien de plus. Écart avec Pages : ses deux boutons sont un contrôle
            segmenté (segment choisi en gris clair, icône sombre), comme notre sélecteur
            Grille / Carte ; nos bascules seront un disque gris à icône blanche.
            Bascules de l'inspecteur (16/12/2026). Retour de Michaël sur l'accent gris : « les
            switchs gris dans la barre d'ajustements ne donnent pas assez clairement l'indication
            de l'état activé (gris sur gris). Devrait-on repasser à des switch bleus ? » Réponse :
            pas l'accent de l'appli, les seules bascules, dont la couleur porte l'état. Cinq
            variantes rendues par sonde, en clair et en sombre (gris actuel, bleu système, bleu
            désaturé, le même avec le titre atténué, vert système) ; choix de Michaël : « le bleu
            désaturé avec le titre atténué ». Fait : couleur nommée `SwitchTint` (69, 122, 194 en
            clair ; 92, 143, 209 en sombre), donnée par `.tint` à la bascule seule
            (`Color.switchTint`), et titre de la carte coupée en couleur tertiaire
            (`SectionSwitch`) ; la bascule d'un calque de masque prend la même teinte. Leçon de
            sonde : une bascule SwiftUI y reste dessinée « fenêtre inactive » (remplissage blanc
            à 5 %) même avec `isActive`, `isKeyWindow`, `controlActiveState` et les notifications
            forcés ; les variantes ont été peintes sur la couche de remplissage (deuxième
            sous-couche d'une bascule activée), le gris recalé sur une capture de Michaël. Pas vu
            à l'écran : que `.tint` atteint bien la bascule mini dans l'appli active.
            Vu par Michaël dans l'appli : « C'est bien oui ! ». Puis une envie de couleur propre
            à l'appli, prise aux coches du site : « juste pour voir si on pourrait avoir une
            petite couleur "flagship" spécifique à l'app. Ça se trouve ça va être moche ». Essais
            par sonde : rose, lavande et pêche unis (jolis en sombre, trop pâles en clair), un
            pêche plus soutenu (#f7b487, son préféré des unis, « même au bleu qu'on avait
            choisi »), et le dégradé du site à 165° (« j'aime beaucoup […] ça donne un petit
            effet "flagship" du logiciel »), à resserrer pour que le pêche vienne plus tôt.
            Prévenu que la bascule du système ne prend qu'une couleur unie ; arbitrage de
            Michaël : « je partirais bien sur du personnalisé. Pas besoin que ça ressemble à 100 %
            au système », arrêts « 0 / 40 / 85 », ramenés à 0 / 30 / 75 après essais dans l'appli
            (« quasi parfait », mais le pêche « un peu plus visible dans le dégradé finalement »),
            et fin sur le pêche pastel du site (#fdd3b3) : j'avais d'abord mis le pêche soutenu de
            mon propre chef, que Michaël a vu « plus soutenu » que la planche qu'il avait choisie.
            Fait : `SunriseSwitchStyle`
            (`.toggleStyle(.sunriseSwitch)`), aux mesures de la bascule mini du système (36 × 16,
            bouton 21 × 13), dégradé lavande, rose, pêche (`SunriseGradient`, la ligne de
            CSS recalculée pour la taille de la piste) ; sans couleur dans une fenêtre inactive,
            estompée si désactivée, liseré avec « Augmenter le contraste », un bouton dessous
            pour le clavier et une bascule du système donnée à VoiceOver. `SwitchTint` retiré.
            Rendu par sonde (le composant est du SwiftUI pur, il s'y dessine vraiment, l'état
            inactif en posant `controlActiveState`). Pas vu : le clic, l'animation du bouton,
            l'anneau de focus au clavier, VoiceOver.
            Sélection (16/11/2026, retour de Michaël après essai du gris : « les photos
            sélectionnées sur la mosaïque se distinguent peu des autres »). Le liseré suivait
            l'accent, qu'une photo avale une fois gris. Premier essai : anneau épais de la
            couleur du texte posé sur le bord de la photo, doublé d'un filet clair (« pas très
            beau, mais ça marche »). Trois variantes montrées à Michaël, rendues par sonde en
            clair et en sombre : cet anneau, un anneau détaché, une plaque grise façon Finder.
            Il préférait la plaque à l'œil, a retenu l'anneau détaché comme plus universel.
            `SelectionRing` : anneau de 2 points à la couleur du texte autour de la photo, dont
            une bande de 3 points à la couleur du fond la sépare ; la bande couvre le bord de
            la photo au lieu de la rétrécir et l'anneau est tracé juste hors de ses limites,
            donc rien ne bouge quand la sélection change. Sert à la mosaïque (vignettes
            carrées ou entières), au groupe choisi sur la carte et à la liste d'export. Vu par
            sonde sur les vraies cellules, en clair et en sombre.
            Essayé à l'écran par Michaël et gardé (« ça me semble très bien »). Pas mesuré
            sous un vrai glissement : le tremblement des curseurs de l'éditeur, à surveiller.
      - [ ] Dans la mosaïque d'un groupe de la carte de tout : offrir photo par photo ce qui
            n'existe que d'un côté (drapeaux, favoris, Show in Finder), si le besoin s'en fait
            sentir.
- [ ] Édition des métadonnées : date de prise de vue, localisation, etc. Cadrage discuté
      avec Michaël le 6/11/2026.
      Date de prise de vue, fait le 6/11/2026 : dialogue Adjust Date & Time (menu Image, en
      mosaïque sur la sélection comme dans l'éditeur sur la photo ouverte, par une valeur de
      focus `adjustDateAction` ; menu contextuel de la mosaïque, clic sur la date du panneau
      Info, bouton quand plusieurs photos sont sélectionnées), deux modes : fixer une date pour toutes, ou décaler chacune d'années, mois, jours,
      heures et minutes (années et mois ajoutés à la demande de Michaël, par le calendrier),
      plus tard ou plus tôt, avec l'avant / après de chaque photo sélectionnée, une à la fois
      à côté de sa vignette (flèches précédente / suivante, de la plus ancienne à la plus
      récente ; demandé par Michaël). En mode décalage, la ligne « After » est un sélecteur de
      date : y saisir la vraie date de la photo affichée en déduit le décalage pour toutes
      (`DateShift(from:to:)`, épelé en années, mois et jours quand le calendrier retombe juste,
      sinon en jours, sinon en heures et minutes écoulées). `LibrarySource.setCaptureDate` / `captureDate(for:)` : sidecar
      (`captureDate`, instant UTC) plus colonne `captureDateOverride` du catalogue (migration
      v5, le tri par date prend la correction d'abord) pour les dossiers, `creationDate` de la
      base de Photos pour Photos. `MetadataEditing` écrit le lot en une étape annulable ; le
      jumeau JPEG d'une paire suit son RAW. Export : `ExportInput.captureDate`, renseigné quand
      la date de la bibliothèque diffère de celle du fichier, réécrit `DateTimeOriginal` dans
      le fuseau du décalage d'origine (sinon celui du Mac, avec le décalage écrit) via
      `ImageMetadataWriter` ; RenderEngine dépend maintenant d'ImageIOKit pour cela. Vérifié
      par tests de bout en bout sur un dossier (correction, export relu, original intact) et
      par fenêtre sonde pour le dialogue. Non vérifié à l'écran : l'écriture dans Photos, et
      le dialogue en feuille dans la vraie fenêtre. Limites : le sélecteur de date de SwiftUI
      n'a pas les secondes sur macOS (le mode « fixer » garde celles de la photo) ; dans
      l'éditeur la correction passe par le menu Image, pas par l'onglet Info ; pas de « revenir à la date d'origine » autrement que par
      l'annulation ; Reste : la localisation.
      Cadrage d'origine :
      - Photos : écriture dans la base de Photos (date, position), sans toucher à l'original,
        donc aussi pour les photos dans iCloud.
      - Dossiers : la correction va dans le sidecar `.qaama`, est reflétée dans le catalogue
        et n'est appliquée à l'EXIF qu'à l'export ; l'original n'est jamais réécrit (comme
        Lightroom, Capture One, darktable pour les RAW).
      - Dates : modification en lot depuis la mosaïque, en absolu et en relatif (ajouter ou
        retirer une heure, un jour, etc.), pour les horloges de boîtier mal réglées.
      - Position : poser le repère sur la carte, recherche de lieu, copie d'une photo vers
        d'autres. Le catalogue doit alors stocker la position (tri, futur filtre par lieu).
      - Tout passe par l'`UndoManager`, lots compris.
      - Plus tard : écrire un `.xmp` standard en miroir (date, position, note, mots-clés)
        pour que les autres logiciels voient les corrections ; `.qaama` reste la vérité. En
        lecture, pas de synchronisation : si un `.xmp` est détecté, proposer dans une boîte
        de dialogue de l'importer vers `.qaama` (dates, etc.). Outils de passerelle entre
        logiciels : à voir ensuite.

Éditeur

- [x] Pile d'ajustements non destructive, ordonnée, activable/désactivable, avec
      undo/redo et comparaison avant/après. Fait le 30/10/2026 : calques dans la recette,
      undo/redo par geste relié au menu Édition. Avant/après le 30/10/2026 (bouton Compare à
      maintenir). Interface des calques faite avec les masques : liste des masques en tête des
      ajustements, refaite le 16/12/2026 (vignettes, cases par masque et par composant, aperçu
      au survol, renommage ; voir la phase 3, masques). Seul reste : glisser pour réordonner.
      Interrupteur par catégorie de réglages (demandé le 11/11/2026), fait : `AdjustmentGroup`
      dans la recette (groupes coupés, valeurs gardées), `AdjustmentSet.effective` pour le
      rendu, `SectionSwitch` en tête de chaque carte de l'inspecteur.
      Noms précis des étapes d'annulation dans le menu Edit (18/11/2026, `EditActionName`).
- [x] Ajustements de base : balance des blancs, exposition, contraste, luminosité,
      hautes lumières/ombres, saturation/vibrance, netteté, réduction de bruit simple,
      vignettage, grain, courbes, niveaux, teinte/saturation sélective, noir et blanc.
      Fait le 30/10/2026 : balance des blancs (température, teinte via `CITemperatureAndTint`),
      exposition, hautes lumières (récupération par `CIHighlightShadowAdjust`, remontée par
      courbe), ombres, point noir (courbe tonale), contraste, vibrance, saturation ; netteté,
      réduction de bruit et vignettage le 30/10/2026 (options du vignettage, rayon, dégradé,
      centre, à ajouter plus tard). Courbes le 30/10/2026 (RGB et par canal, spline monotone,
      `CIColorCurves` en sRGB), noir et blanc avec mélangeur de canaux et grain le 30/10/2026.
      TSL le 30/10/2026 (huit plages, cube 3D `CIColorCubeWithColorSpace` construit en Swift).
      Pipette de gris neutre le 09/12/2026, demandée par Michaël sur une capture de la carte
      White Balance de Photomator : « Implémenter la sélection du gris neutre avec le color
      picker sur l'image ». Une ligne « Neutral Gray » et son bouton pipette dans la carte
      (`WhiteBalanceCard`), un outil du canevas (`NeutralGrayOverlay` : pointeur pipette, carré
      lu dessiné à sa pointe, un clic choisit, glisser et pincer déplacent et zooment), le calcul
      dans `WhiteBalance` (RenderEngine) et l'action dans `EditorModel.pickNeutralGray`, une
      seule étape d'annulation (« Pick Neutral Gray »). Un choix par prise de pipette, comme un
      sélecteur de couleur ; Échap la repose avant de quitter l'éditeur.
      - Où lire la couleur : dans ce que reçoit la balance des blancs du calque édité
        (`RenderPipeline.whiteBalanceUpstream`), donc l'original pour la photo entière et le
        rendu des calques précédents pour un calque masqué, pas dans ce que montre l'écran : la
        balance vient en premier dans un calque, et ce qui suit (courbes, LUT) peut reteinter.
        D'où pas de `NSColorSampler`, le sélecteur du système : il lit un pixel de l'écran, après
        tous les réglages, et ne dit pas où dans la photo.
      - Calcul : sondé, `CITemperatureAndTint` est une matrice sur la lumière linéaire (un pixel
        mélangé sort comme la combinaison des trois primaires), que Core Image garde pour lui.
        Plutôt qu'une formule à nous, la pipette interroge le filtre : méthode de Newton sur la
        dominante restante, trois rendus d'un pixel par pas (0,4 ms chacun), quatre ou cinq pas.
        Mesuré en Debug sur 24 MP : 6 à 9 ms par choix, lecture du carré comprise (130 ms le
        tout premier, décodage et compilation des noyaux). Ce que la pipette trouve est donc
        juste pour le rendu quoi que fasse le filtre.
      - Leçon : le filtre ne fait rien à moins d'un centième de curseur du neutre (rien à 0,01,
        le décalage attendu dès 0,02). Une pente mesurée avec un pas de 0,01 y était nulle et la
        recherche restait à zéro : le pas de mesure est de 0,05.
      - Limite constatée, à arbitrer : le curseur de température réchauffe bien plus qu'il ne
        refroidit. À +1 (cible 4000 K) un gris sort avec rouge/bleu = 2,6 ; à −1 (cible 9000 K)
        bleu/rouge = 1,5 seulement, et une cible à 31 500 K n'atteint que 2,8. Une dominante
        chaude forte (lumière tungstène sur un JPEG réglé lumière du jour) dépasse donc le
        curseur : la pipette s'arrête à −1 et corrige ce qu'elle peut. Pistes : graduer le
        curseur en mireds, symétrique, ou déplacer le blanc de départ du filtre plutôt que sa
        cible ; les deux changent le rendu des retouches existantes, d'où la décision laissée à
        Michaël.
      Balance des blancs automatique le 16/12/2026, demandée par Michaël (« Tu penses que c'est
      faisable un mode "Auto" pour White balance ? », puis « Ok, vas-y avec le bouton » après le
      choix proposé entre un bouton et un mode enregistré dans la recette). Un bouton « Auto »
      dans la ligne Neutral Gray de la carte, qui écrit température et teinte en une étape
      d'annulation (« Auto White Balance ») : la recette garde des valeurs, pas de nouvelle
      analyse à chaque rendu (vignettes, `PreviewCache`, exports). `WhiteBalance.automatic`
      (RenderEngine) estime la couleur de la lumière puis réutilise `neutralizing`, le calcul de
      la pipette ; `EditorModel.autoWhiteBalance` lit la même image qu'elle
      (`whiteBalanceInput`), et sur un calque masqué ne compte que ce que tient le masque
      (passé dans l'alpha, prémultiplié, il survit à la réduction).
      - Estimation : image réduite à 256 px, Shades of Gray (norme 6, Finlayson et Trezzi 2004)
        pour une première estimation, puis trois tours sur les seuls pixels qui paraissent gris une
        fois elle retirée (écart toléré 25 %, 15 %, 8 %), arrêt si moins de 2 % restent. Écartés
        dès le départ : les pixels trop sombres (bruit) et les brûlés.
      - Leçon : réduire par Lanczos fait déborder ses lobes au-delà du blanc brûlé près d'un
        bord, qui n'était alors plus le plus clair et comptait. Réduction par divisions par deux
        en bilinéaire (moyenne 2×2, sans dépassement).
      - Leçon : « brûlé » = deux canaux au moins au plafond de l'image. Avec un seul, la surface la
        plus claire d'une scène sous une lumière colorée (qui touche le plafond par un canal)
        était écartée, et c'était justement le meilleur neutre.
      - Limites : une lumière colorée voulue (coucher de soleil, bougie) est neutralisée elle
        aussi, comme dans tout automatisme ; la dominante chaude forte bute sur le curseur, comme
        la pipette (ci-dessus). Testé sur des scènes générées (pelouse majoritaire, fenêtre
        brûlée, masque) ; non essayé sur les photos de Michaël.
      Luminosité (« Brightness ») et blancs (« Whites ») le 17/12/2026. Michaël demandait s'il
      fallait une luminosité en plus de l'exposition (« Faudrait-il ajouter en plus un paramètre
      brightness ? ») ; l'agent a répondu oui à condition qu'elle diffère de l'exposition, et
      surtout pas `CIColorControls.brightness`, qui ajoute une constante (noirs grisés, blancs
      écrêtés), le « Brightness » des vieux logiciels que Lightroom a retiré en 2012. Réponse de
      Michaël : « Excellent cet historique du brightness qui fonctionne de la vieille manière
      (celle que je connaissais) et qui est finalement quasi inutilisable pour de la photo
      (coucou Paint Shop Pro 8 que j'utilisais) […] ton approche me convient. » Whites, proposé
      par l'agent comme pendant du point noir, est voulu aussi par Michaël (« Je voulais aussi
      qu'on implémente "Whites" :) »). Deux curseurs de la carte Light (Exposure, Brightness,
      Highlights, Shadows, Whites, Black Point, Contrast), dans le groupe `light`, donc coupés
      par son interrupteur et disponibles sur les masques.
      - `BrightnessAndWhites` (RenderEngine), après texture et clarté, avant point noir et
        contraste. Une courbe en valeurs d'affichage : luminosité par le « bias » de Schlick
        (1994), x / ((1/t − 2)(1 − x) + 1), qui mène le gris moyen à t (0,8 au maximum, environ
        1,5 IL, 0,2 au minimum), croissante pour tout t, son inverse étant la même courbe avec
        1 − t, et de pente finie au noir (t / (1 − t)) : ni bruit gonflé ni ombres écrasées.
        Première version, le jour même, en x + a·x(1 − x) avec a = 0,8 (gris moyen à 0,7) ;
        Michaël, à l'usage : « il faudrait peut-être pouvoir aller plus loin dans les valeurs de
        brightness ». Cette bosse ne peut pas dépasser a = 1 (0,75) sans redescendre avant le
        blanc, d'où le changement de courbe. Blancs x + c·x³, +1 amène 0,75 au blanc et écrête au-delà, −1
        descend le blanc à 0,75 sans jamais replier la courbe (pente 0,25 au plus bas).
      - La courbe est lue sur le canal le plus fort de chaque pixel et appliquée comme un seul
        gain aux trois canaux : teinte et saturation gardées, et aucun canal poussé au-delà du
        blanc par la courbe (un ciel bleu saturé dont le bleu est déjà au plafond ne blanchit
        pas, contrairement à une courbe par canal). Le gain est une fonction d'une seule valeur :
        une table de 4 096 échantillons en lumière linéaire lue par `CIColorCurves`, multipliée
        à l'image par `CIMultiplyCompositing`, sans noyau maison. Table en cache pour les quatre
        derniers réglages, 1 ms à construire en Debug.
      - Leçon (sondé) : `CIColorCurves` rend des valeurs au-dessus de 1 (un gain de 3 passe) et
        prolonge ses extrémités hors de son domaine. Au-dessus du blanc (HDR, marge d'un RAW), le
        gain est donc celui du blanc : 1, sauf blancs baissés, qui descendent tout d'autant.
      - Mesuré (`render/brightness-whites`, 24 Mpx) : 3 ms par position en Release, 5 ms en
        Debug ; 1,2 et 3,7 ms sur la copie réduite.
      - Réglages à juger à l'usage par Michaël (portée de 0,3 pour la luminosité, étendue des
        blancs de 0,25).
      Niveaux abandonnés (couverts par point noir et courbes, comme dans les éditeurs RAW
      récents) ; à rouvrir si Michaël y tient.
      Vignette refaite le 11/11/2026, en deux temps. D'abord trois réglages façon Photomator
      (exposition des coins, point noir des coins, douceur) : rejeté par Michaël à l'usage, trop
      fort au maximum et un ovale trop lisible à douceur 100 %. Ensuite les cinq réglages de
      LightCraft (open source, MIT ou Apache 2.0, `github.com/storytold/lightcraft`), qui sont
      ceux des développeurs RAW : quantité (−1 assombrit jusqu'au noir, +1 éclaircit vers le
      blanc), point médian, fondu, rondeur (−1 rectangle arrondi qui suit le cadre, 0 ovale,
      +1 cercle) et hautes lumières (les zones claires résistent à l'assombrissement). Plus un
      interrupteur, qui garde les réglages dans la recette quand la vignette est coupée.
      `VignetteRenderer` reprend la correspondance réglages → forme de LightCraft (début
      0,15 + 0,95 × point médian, largeur 0,05 + 1,1 × fondu, donc jamais de bord dur même à
      fondu 0 ; superellipse d'exposant 2 à 8), réécrite en filtres Core Image sans noyau
      maison : deux `CILinearGradient` portent les coordonnées dans le rouge et le vert, puis
      `CIColorPolynomial`, `CIGammaAdjust` et `CIColorMatrix` calculent la distance et le fondu.
      `VignetteRenderer.Shape` porte la même formule en Swift pur et un test vérifie que l'image
      du masque lui correspond. La vignette suit le cadre recadré et non plus l'image entière.
      Mesuré sur GPU, cache de Core Image coupé : 6 ms à 24 Mpx et 10 ms à 45 Mpx (12 ms avec
      rondeur négative et hautes lumières), contre 5 et 9 ms pour l'ancien `CIVignetteEffect`.
      - Leçon : `CIToneCurve` travaille en valeurs d'affichage (sRGB), pas en lumière linéaire :
        le point noir à fond déplace le noir de 0,15 en sRGB.
      - Leçon : pour chronométrer un rendu Core Image, couper `cacheIntermediates` et changer un
        réglage à chaque passe, sinon les passes suivantes sortent du cache (0,1 ms mesuré à
        tort). Un filtre couleur appliqué après un recadrage peut rendre l'étendue infinie
        (`CIColorClamp` sur le transparent) : recadrer en dernier.
      - Le champ `vignette` de la recette passe d'un nombre à un objet : les sidecars qui
        portaient l'ancienne vignette ne se relisent plus (pas de rétrocompatibilité à ce stade).
- [x] Texture et clarté, demandées par Michaël le 24/11/2026 (« Ajouter les filtres texture et
      clarté pour les ajustements »). Fait le même jour.
      - Deux curseurs de −1 à +1 dans la carte Effects, au-dessus de Dehaze (le groupe où
        LightCraft et Lightroom les rangent) : `AdjustmentSet.texture` et `clarity`, utilisables
        dans un calque masqué comme les autres. Choix de ma part, à déplacer si Michaël les
        préfère dans Detail ou Light.
      - Réglages et formules de LightCraft (`local_tone_delta` dans `finish.rs`, rayons dans
        `craft-libs`, MIT ou Apache 2.0, noté dans `LocalContrast.swift`) : le détail est l'écart,
        en stops, entre la luminance d'un pixel et une copie lissée, et le pixel est éclairci ou
        assombri d'une part de cet écart, les trois canaux par le même gain (les couleurs ne
        bougent pas). Texture : flou gaussien de 0,18 % du grand côté, 1,1 stop par stop de
        détail, atténué sur les bords forts, 67 % de la force en négatif. Clarté : base lissée
        sur 1,2 % du grand côté par un filtre guidé (qui ne lisse pas à travers les bords, donc
        peu de halo), 0,85 stop par stop, en entier dans les tons moyens et à 35 % aux extrêmes.
        Les rayons suivent la taille de l'image : aperçu et export donnent le même rendu.
      - Place dans la chaîne : après hautes lumières et ombres, avant le point noir, le contraste
        et les courbes, donc sur des tons encore proportionnels à la lumière.
      - Écrit en filtres Core Image sans noyau maison (`LocalContrast`) : le logarithme et la
        forme du détail sont des tables 1D (`CIColorCurves` lu en linéaire, avec son domaine)
        construites une fois ; le curseur ne règle qu'un exposant (`CIGammaAdjust`), rien n'est
        construit par mouvement. Écart avec LightCraft : le poids des tons moyens est un mélange
        du gain avec 1 (`CIBlendWithMask`) et non un facteur de l'exposant, identique au premier
        ordre.
      - Mesuré sur GPU, cache de Core Image coupé, un réglage en amont changé à chaque passe :
        à 24 Mpx, texture 5,6 ms, clarté 7,4 ms, les deux 10,3 ms (rendu sans eux : 2 ms) ; à
        45 Mpx, 9,8, 11,2 et 17,4 ms. Première version : 12, 14 et 41 ms à 24 Mpx.
      - Leçon : ce qui coûte est le nombre de passes sur l'image pleine taille, pas les flous.
        `CI_PRINT_TREE=4` montre les passes : chaque flou relisait l'image entière, et la
        réduction de Core Image (`CILanczosScaleTransform`) prend deux passes par division par
        deux. Les deux réglages lissent maintenant une même copie réduite, dont la première
        division par deux est une simple mise à l'échelle (quatre pixels lus pour un, une passe)
        faite sur l'image avant le passage en stops.
      - Leçon : `CIGuidedFilter` ne lisse que si on lui donne une copie plus petite que le guide,
        et il réduit ce guide sans le moyenner : un motif fin (rayures de 6 px) ressortait en
        vagues plus fortes que le motif. Écarté une deuxième fois (voir le débruitage) ; le
        filtre guidé est réécrit en filtres simples (moyenne, variance, deux flous) sur la copie
        réduite, la variance calculée depuis les écarts à la moyenne locale pour tenir dans des
        demi-flottants.
      - Leçon : forcer l'alpha à 1 avec `CIColorMatrix` rend l'étendue infinie, et un filtre
        qui lit l'étendue (flou borné, réduction) rend alors une image vide sans rien dire :
        recadrer aussitôt.
      - Limite connue : les copies lissées passent par des demi-flottants, soit des pas de
        0,007 stop ; un aplat peut bouger de 0,7 % à fond de curseur sur GPU (2 à 3 % avec le
        rendu logiciel des tests, qui arrondit vers le bas). Pas de bandes vues sur l'essai.
      - Jugé à l'œil sur un seul fond d'écran du système (Sonoma Horizon : vignes, arbres, ciel),
        pas encore sur les photos de Michaël : forces et rayons sont ceux de LightCraft, à
        ajuster après son essai.
- [x] Clarté sélective (« Selective Clarity »), demandée par Michaël le 09/12/2026 (« Implémenter
      les filtres "Selective clarity" », avec une capture de la carte de Photomator : un
      interrupteur, un sélecteur Shadows / Midtones / Highlights, deux curseurs Texture et
      Clarity). Fait le même jour.
      - Carte « Selective Clarity » à interrupteur, sous Effects : la gamme tonale choisie montre
        ses deux curseurs (−1 à +1), les deux autres gardent les leurs, soit six valeurs.
        `AdjustmentSet.selectiveClarity` (`SelectiveClarity`, absent tant que tout est neutre),
        groupe `AdjustmentGroup.selectiveClarity`, utilisable dans un calque masqué. Elle s'ajoute
        aux curseurs Texture et Clarity de la carte Effects, qui restent. Annulation nommée par
        gamme et curseur (« Shadows Texture »), « Highlights » et « Texture » seuls étant déjà
        pris par Light et Effects.
      - Rendu : les deux bandes de Texture et Clarity (`LocalContrast`), dont le montant dépend
        du ton autour de chaque pixel. Ce ton est la moyenne locale sur la portée de la clarté
        (1,2 % du grand côté, lue sur la copie réduite) : une zone est pesée en entier, et le
        fondu d'une gamme à l'autre ne porte aucun détail à lui. Les copies lissées, qui sont le
        gros du coût, sont partagées avec les curseurs de la photo entière.
      - Limites des gammes, choix de ma part (Photomator n'a pas été mesuré) : les ombres cèdent
        aux tons moyens de −2,3 à −0,3 stop autour du gris moyen, les tons moyens aux hautes
        lumières de +0,3 à +2,3 (`shadowsFade`, `highlightsFade`), soit des milieux de fondu vers
        30 % et 70 % à l'écran. Les trois parts font toujours 1 : la même valeur dans les trois
        gammes donne le curseur de la photo entière (vérifié par un test pour Texture). La
        clarté par gamme n'a pas la pondération des tons moyens du curseur Clarity : la gamme
        en tient lieu.
      - Calcul sans noyau maison : le gain en stops est le produit montant × forme du détail,
        deux images signées. Gardées dans 0…1, `a = (1 + montant) / 2` et `s = (1 + forme) / 2`,
        on a `a × s + (1 − a) × (1 − s) = (1 + montant × forme) / 2` : deux produits de nombres
        positifs, faits par une seule multiplication dans deux canaux, puis leur somme, puis
        une table d'exponentielle. Le poids est donc dans l'exposant, comme chez LightCraft, et
        non un mélange du gain avec 1 comme pour les tons moyens du curseur Clarity. Seule table
        refaite par position de curseur : le montant de chaque ton (1 024 entrées).
      - Mesuré (`render/selective-clarity`, les trois gammes et les deux bandes réglées) : à
        24 Mpx 5,1 à 5,7 ms en Release et 5,4 à 6,0 en Debug ; sur la copie réduite 2,6 à 3,7 ms
        et 3,5 à 4,0. Texture et Clarity seuls n'ont pas bougé (2,7 et 3,2 ms à 24 Mpx). La table par
        position coûtait 0,2 ms en Debug en appelant `rangeWeights` par entrée, 0,04 ms avec les
        parts des gammes calculées une fois.
      - Leçon : une image de synthèse faite de `CIRandomGenerator` passé dans `CIColorMatrix` a
        des valeurs aberrantes (l'alpha du bruit est aléatoire et la matrice divise par lui :
        luminances de plusieurs centaines). La réduction Lanczos y creuse du négatif et la
        moyenne locale n'a plus de sens : j'ai cherché longtemps dans le rendu un défaut qui
        était dans ma sonde. Borner le bruit (`CIColorClamp`) et matérialiser l'image en pixels
        (`createCGImage`) avant de juger : Core Image rééchantillonne un générateur à chaque
        échelle, pas une photo.
      - Leçon : les tests à 256 px ne passent pas par la copie réduite et leurs images ont un
        ton uniforme. Ajout d'un test sur une image de 2 048 px, sombre à gauche et claire à
        droite (`theTonalRangeIsReadAroundEachPixel`).
      - Reste à voir : jugé sur une image de synthèse seulement (dégradé, grain, taches), pas sur
        les photos de Michaël ; les limites des gammes sont à ajuster après son essai. Le
        sélecteur ne marque pas les gammes déjà réglées, à la différence des pastilles du
        mélangeur de couleurs.
- [x] Débruitage (« Denoise »), étape 1, demandé par Michaël le 19/11/2026. Fait le même jour.
      - Deux curseurs, luminance et couleur, dans une carte « Denoise » à interrupteur, à la place
        de l'ancien curseur « Noise Reduction » de la carte Detail (`CINoiseReduction` appliqué
        tard dans la chaîne, sur un bruit déjà amplifié par l'exposition et les courbes).
      - Le débruitage appartient au décodage, pas à la chaîne : `AdjustmentSet.denoise`
        (`Denoise`, deux quantités optionnelles) n'est lu que sur le calque global
        (`EditRecipe.sourceDenoise`) et la carte est absente d'un calque masqué. Une quantité
        absente laisse le réglage par défaut de la photo ; zéro est donc un vrai réglage (un RAW
        reçoit du débruitage de couleur par défaut : 0,5 sur les RAF essayés, 0 en luminance à
        160 ISO). Les curseurs partent de ces valeurs par défaut (`SourceImage.defaultDenoise`).
      - RAW : les réglages du moteur d'Apple (`CIRAWFilter.luminanceNoiseReductionAmount` et
        `colorNoiseReductionAmount`), qui connaît le capteur et la sensibilité. `RAWDecoder` garde
        le filtre du premier décodage, sous verrou (`Mutex`), et `SourceImage.image(denoise:)`
        redemande une image à chaque position du curseur.
      - JPEG, HEIC et RAW sans ces réglages : `DenoiseFilter`, en filtres Core Image sans noyau
        maison, en valeurs d'affichage (courbe sRGB). Couleur : la luma de l'image et les couleurs
        d'une copie floutée à demi-échelle (rayon 8 px au maximum). Luminance : `CINoiseReduction`.
        C'est le niveau « simple » : au maximum, les couleurs bavent un peu autour des contours
        très saturés.
      - Retouches : un remplissage copie le grain qui l'entoure, donc il dépend du débruitage.
        `EditorModel` recalcule les remplissages 300 ms après le dernier changement de débruitage,
        en gardant les anciens à l'écran entre-temps, et un rendu demandé pendant ce délai calcule
        les siens (`currentFills`).
      - Le brouillon d'un RAW (demi-échelle, affiché un instant à l'ouverture) ne porte pas le
        débruitage de la recette : il arrive avec la pleine résolution.
      - Mesures (RAF public de X-T4, 26 Mpx, raw.pixls.us, contexte Metal comme celui du canevas,
        vue de 3000 px, Debug) : curseur de luminance sur le décodage 5 à 15 ms par position en
        vue entière et 2 à 7 ms à 100 % ; curseur de couleur 17 à 20 ms en vue entière (au-dessus
        d'une image, c'est le moteur RAW sur le GPU) ; ensuite un autre curseur (exposition) sur
        un débruitage stabilisé : 2 ms, Core Image garde l'image. Même image en non-RAW :
        luminance 5 à 6 ms, couleur 4 à 11 ms (15 à 70 ms avant de flouter à demi-échelle).
      - Leçon : changer un réglage de bruit sur le même `CIRAWFilter` ne refait pas le
        dématriçage (Core Image garde cet étage), alors qu'un nouveau filtre sur le même fichier
        redécode tout (250 à 700 ms).
      - Leçon : ne pas marquer en `insertingIntermediate(cache: true)` une image par position de
        curseur. Mesuré sur 40 positions : 6 Go d'empreinte et des rendus de 25 à 260 ms, contre
        une empreinte stable et 18 ms sans marquage. Une image réutilisée telle quelle est gardée
        par Core Image sans qu'on le demande.
      - Leçon : `CIGuidedFilter` (lissage guidé par les contours) a donné des couleurs fausses et
        des taches sur l'essai : écarté. Le flou de couleur en lumière linéaire fait des taches
        arc-en-ciel sur fond clair : le faire en valeurs d'affichage.
      - Limite : pas de RAW bruité à haut ISO dans les fichiers publics essayés (160 ISO, poussés
        de 3 IL pour voir le bruit), où le curseur de luminance du moteur RAW agit peu puisqu'il
        se cale sur la sensibilité. La qualité à haut ISO reste à juger par Michaël sur ses photos.
      - Retour de Michaël le 19/11/2026, à l'usage : « pas mal » ; le curseur de luminance floute
        un peu la photo, mais aide à petites doses. Pas de suite prévue : c'est le comportement
        attendu d'un débruitage sans modèle, et le développement des RAW bruités peut passer par
        un outil dédié (PureRAW).
      - Le champ `noiseReduction` disparaît de la recette : les sidecars qui le portaient
        s'ouvrent sans lui (pas de rétrocompatibilité à ce stade).
- [x] Recadrage, redressement, rotation, perspective simple.
      Fait le 30/10/2026 : cadre à poignées, grille des tiers, rapports verrouillables
      (original, carré, 3:2, 4:3, 16:9, 5:4), redressement ±45° avec rognage automatique des
      coins, quarts de tour, retournement. Perspective faite le 16/12/2026 (plus bas).
      Rapports personnalisés et préréglages de rapports faits le 22/11/2026 (demande de
      Michaël : « Ajouter le système de presets pour les ratios de crop ») :
      - « New Ratio… » dans le menu Aspect demande le rapport en un seul champ (« 7:5 »,
        « 7 x 5 », « 2,39:1 », ou un seul nombre pour un rapport à 1), l'applique au cadre et le
        garde dans le menu pour toutes les photos ; « Remove Ratio » l'en retire.
      - Choix : un préréglage de rapport n'est que deux nombres (`CropRatio`), nommé par eux.
        Retour de Michaël le même jour : « Pourquoi pas avoir un nom optionnel à saisir (ça
        permet de choisir un nom type "Ratio A4") » ; le reste « répond déjà largement au
        besoin ». Ajouté : second champ « Name (optional) », le nom remplace les nombres dans le
        menu. Saisir sous un nom un rapport déjà dans la liste de l'utilisateur le renomme sur
        place ; les rapports livrés gardent leur nom. Créer un rapport personnalisé et l'enregistrer sont le même geste.
        2:3 et 3:2 sont deux rapports (cadre debout ou couché). Un rapport de même valeur qu'un
        rapport déjà listé (6:4 pour 3:2) n'est pas ajouté : c'est le listé qui est appliqué.
      - La recette garde la valeur du rapport, jamais une référence à la liste : retirer un
        rapport ne change aucune photo ; un cadre verrouillé sur un rapport qui n'est plus
        listé l'affiche dans le menu (« 1.67:1 »).
      - Stockage : `Crop Ratios.json` dans Application Support (`CropRatioStore`, EditorKit),
        dans l'ordre d'ajout. Ajouter ou retirer un rapport de la liste n'est pas annulable
        (comme les préréglages d'ajustements) ; l'appliquer l'est (« Aspect Ratio »).
      - Le `Picker` est devenu un `Menu` contenant un `Picker` en ligne : il fallait des
        commandes (New Ratio…, Remove Ratio) sous les choix.
      - Vérifié par tests (lecture de la saisie, doublons, relecture du fichier) et par
        compilation de l'appli. Non vérifié à l'écran : le rendu du menu dans la colonne, le
        bouton « Add » grisé tant que la saisie n'est pas un rapport, le sous-menu.
      - Rotations et retournements dans le menu Image, le 22/11/2026 (demande de Michaël :
        « ajouter des entrées "Rotate left" / "Rotate right" (+ Flip et Mirror) dans le menu
        Image, y compris quand on est en mode mosaïque ») : Rotate Left (⌘L), Rotate Right (⌘R),
        comme Aperçu, Flip Horizontal, Flip Vertical. Sur la photo ouverte dans l'éditeur
        (`EditorModel.apply`), sinon sur la sélection de la grille (`BatchEditing.apply`, une
        seule étape d'annulation, réglages conservés, même chemin d'écriture que le collage
        d'ajustements : rendu complet par photo).
        - « Flip et Mirror » nommés Flip Horizontal (miroir) et Flip Vertical, comme Photos et
          Aperçu : à confirmer par Michaël.
        - `GeometryChange` (EditModel) : la recette retourne d'abord, tourne, puis redresse et
          recadre ; tourner ou retourner l'image *telle qu'on la voit* touche donc plusieurs
          champs. Le cadre tourne avec l'image, le rapport verrouillé s'inverse (3:2 devient
          2:3), un miroir inverse les quarts de tour et l'angle de redressement. Testé en
          comparant où atterrit un point de l'original avant et après.
        - Défaut corrigé au passage : les boutons de l'outil de recadrage ne changeaient qu'un
          champ. Sur une photo recadrée, un quart de tour laissait le cadre en place (il montrait
          donc une autre partie de l'image), et « Flip » après un quart de tour retournait
          verticalement.
        - Vérifié par tests (46 EditModel, 104 EditorKit) et compilation. Non vérifié à
          l'écran : les entrées du menu, leur état grisé, la mise à jour des vignettes après
          une rotation depuis la grille, sur dossier comme sur Photos.
        - Bouton « Rotate Left » dans la barre d'outils (demande de Michaël le même jour : « un
          icône rotate left dans la barre d'outil en haut à droite, y compris quand on est en
          mosaïque ») : `RotateLeftButton`, placé avant les onglets de l'inspecteur dans
          l'éditeur et avant le bouton de l'inspecteur au-dessus de la grille et de la carte,
          grisé sans sélection, absent d'une source non modifiable. L'action de la sélection est
          remontée de la grille dans `LibraryContentView`, qui tient la barre d'outils ; menu et
          bouton passent par la même.
          Retour de Michaël sur capture : dans l'éditeur le bouton partageait la capsule du
          curseur de zoom (« Peut-être pas une bonne idée de l'inclure à la barre de zoom ») :
          deux éléments voisins de la barre d'outils sans `ToolbarSpacer` entre eux sont
          regroupés par le système, même de placements différents. Espaceurs fixes autour du
          bouton. Et « les barres de zoom manquent de padding-x », mosaïque comprise : marge
          commune `toolbarSliderInsets()` (14 pt, contre 8 pour la mosaïque et 0 pour le canevas).
        - Pas fait : ces commandes dans le menu contextuel de la grille.
      - Pas fait : les rapports livrés ne proposent toujours pas l'orientation debout (2:3,
        4:5… se créent à la main), ni tailles fixes en pixels.
      - Perspective, le 16/12/2026. Michaël : « on attaque la perspective dans le recadrage »,
        capture de Photomator à l'appui (section Perspective, curseurs Vertical et Horizontal en
        %, une icône de forme à chaque bout).
        - Modèle : `Geometry.verticalPerspective` et `horizontalPerspective`, -100 à 100 %,
          absents du document quand ils valent 0 (les sidecars sans perspective restent ce qu'ils
          étaient et se relisent). Ordre de la recette : miroir, quarts de tour, perspective,
          redressement, recadrage. La perspective s'applique donc à l'image telle qu'elle est
          tournée, comme on la voit.
        - Choix : une vraie bascule du plan de l'image devant l'appareil (homographie
          `K·R·K⁻¹`, focale prise égale à la diagonale, un objectif normal), pas un trapèze tiré
          aux coins : une façade redressée garde ses proportions, ses étages du haut
          s'allongent. ±100 % = 40° de bascule. Négatif en vertical élargit le haut (verticales
          qui fuyaient vers le haut, appareil levé), négatif en horizontal agrandit le côté
          gauche. La bascule est une seule rotation autour d'un axe dans le plan de l'image (pas
          deux rotations enchaînées, qui ne commutent pas) : un quart de tour ou un miroir
          tourne ou reflète l'axe, si bien que `GeometryChange` reste exact (un quart de tour
          échange vertical et horizontal, un miroir horizontal inverse l'horizontal).
        - `ReferenceFrame` (EditModel) porte tout le calcul, pour le rendu comme pour les
          correspondances de points des masques et des retouches : où tombent les coins, et le
          cadre gardé, le plus grand rectangle aux proportions de l'image sans zone vide.
          Trouvé par un petit programme linéaire (centre et échelle ; une contrainte par bord du
          quadrilatère, optimum là où trois se rejoignent ; à égalité, le milieu, pour qu'une
          correction symétrique garde un cadre centré). Sans perspective, c'est le calcul
          d'avant (rectangle centré, `inscribedScale`), vérifié égal par test.
        - Leçon : aux réglages forts, la bascule agrandit le côté proche, et le cadre gardé
          faisait jusqu'à deux fois la taille de l'original (export suréchantillonné).
          L'homographie est ramenée à l'échelle 1 au centre de la photo, et le cadre gardé est
          plafonné à la taille de l'original.
        - Rendu : `GeometryRenderer` passe, quand il y a de la perspective, par un seul
          `CIPerspectiveTransformWithExtent` (perspective et redressement ensemble) sur l'image
          tenue à ses bords (`clampedToExtent()`), puis coupe le cadre gardé. Sans perspective,
          le chemin d'avant (rotation affine) ne change pas.
        - Les masques par modèle (sujet, ciel…) sont recalculés quand la perspective change,
          comme pour l'angle ; nom d'annulation « Perspective ».
        - Inspecteur : section Perspective sous Crop & Straighten, deux `AdjustmentSlider` avec
          `SliderEnds` (symboles système `trapezoid.and.line.vertical` et `.horizontal`, tels
          quels au bout positif, en miroir au bout négatif, largeur fixe pour que les pistes
          s'alignent).
        - Vérifié : tests (60 EditModel, 164 + 18 RenderEngine, 164 EditorKit), dont rectangle
          gardé maximal, aller-retour des points, quarts de tour et miroirs avec perspective,
          repère rouge rendu là où la correspondance le dit ; rendu d'une mire à -50, +50, -100 %
          regardé à l'œil ; inspecteur capturé hors écran, clair et sombre ; compilation de
          l'appli. Non vérifié à l'écran : la fluidité du curseur sur une grande photo ou un
          RAW, le canevas pendant le glisser, l'enregistrement dans Photos.
        - Pas fait : une grille plus serrée sur le canevas pendant le réglage (pour aligner
          les verticales), une correction automatique.
      - Masques dessinés qui suivent la photo, le 17/12/2026. Michaël, après avoir essayé la
        perspective : « J'ai ajouté un masque à la photo éditée (masque radial) […] le masque ne
        bouge pas de position. Est-ce que le résultat attendu est que le masque bouge également
        plutôt que de rester fixe ? C'est en tout cas le comportement dans Photomator », puis
        « j'avais vu ça pour la rotation en effet ». Le défaut datait des masques (30/10) : les
        dégradés et le pinceau étaient décrits dans le repère de l'image redressée, et restaient
        donc fixes à l'écran pendant que le contenu bougeait dessous, avec le redressement, les
        quarts de tour, le miroir, et maintenant la perspective. L'entrée de FEATURES.md sur la
        perspective affirmait à tort que les masques restaient sur ce qu'ils couvrent.
        - Deux voies proposées : décrire les masques dessinés sur l'original, comme les retouches,
          et les faire passer par la géométrie de la photo au rendu ; ou recalculer leurs points
          à chaque changement de géométrie (plus léger, approché sous perspective, avec des
          arrondis qui s'accumulent). Michaël : « Go pour l'option 1 ».
        - Modèle : centres, extrémités, points du pinceau sur l'original (unités, origine en
          haut à gauche, avant toute géométrie), rayons en part du grand côté de l'original,
          angle sur l'original. Pas de conversion des recettes existantes (pas de compatibilité
          à tenir pour l'instant) : un masque dessiné sur une photo déjà tournée ou redressée
          se retrouve décalé et se replace à la main.
        - Rendu : `MaskRenderer` dessine chaque composant dessiné sur l'emprise de l'original
          puis lui applique `GeometryRenderer.straighten`, exactement comme à la photo ; une
          ellipse sous perspective se déforme comme le contenu. Les plages (luminance, couleur)
          lisent toujours l'image de référence, les masques par modèle y sont toujours calculés.
        - Canevas : `MaskOverlay` passe par `sourcePoint(fromDisplayed:)` et
          `displayedPoint(fromSource:)`, comme les retouches ; l'ellipse est tracée point par
          point (96 segments) à travers la géométrie, les poignées de rotation et de douceur
          gardent leur distance à l'écran, les glissers se mesurent en pixels de l'original.
          Le rayon du curseur du pinceau se mesure là où est le pointeur. Au passage, l'ellipse
          et le curseur ne sont plus à la taille du cadre recadré mais à celle du rendu (ils
          étaient trop petits sur une photo recadrée). Coût : 3 µs par point converti en Debug,
          moins d'une milliseconde par image du glisser.
        - Un nouveau dégradé se pose toujours sur ce que montre le canevas (au milieu, vers le
          bas de l'écran, taillé sur l'image affichée) : `EditorModel.placedOnOriginal(_:)`
          convertit sa place par défaut vers l'original, sans quoi un dégradé linéaire ajouté à
          une photo tournée serait parti de côté.
        - Vérifié : tests (rendu d'un dégradé radial et d'un coup de pinceau là où la géométrie
          emmène leur point, pour miroir, quart de tour, angle, perspective et le tout combiné ;
          pose d'un nouveau dégradé sur une photo tournée et recadrée), compilation de l'appli
          et des benchmarks. Non vérifié à l'écran : les poignées sous forte perspective.
- [ ] Préréglages (sauvegarde/import de recettes), copier/coller les ajustements.
      Fait le 30/10/2026 : préréglages en fichiers JSON dans Application Support (appliquer,
      enregistrer, supprimer), copier/coller des ajustements entre photos (le recadrage reste
      propre à chaque photo). Reste : import/export de préréglages, dossiers de préréglages.
      Préréglages d'export, mise à jour (30/12/2026, demande de Michaël : « une nouvelle entrée
      de menu "Update [preset name]" ») : réglages modifiés après le choix d'un préréglage, le
      menu affiche toujours « Custom » et propose « Update “nom” », comme à l'import. Le dernier
      préréglage choisi ou enregistré est retenu d'un export à l'autre, comme les réglages.
- [x] LUT, demandé par Michaël le 16/11/2026 (« un peu comme dans Photomator », avec un aperçu
      des LUT avant d'en choisir un, et des fichiers importés qui restent dans l'appli).
      Fait le 16/11/2026.
      - Recette : `AdjustmentSet.lut` (`LUT` : interrupteur, nom de la table, intensité 0 à 1),
        donc par calque et masquable comme le reste. La recette porte le **nom** de la table, pas
        ses couleurs (36 000 à 275 000 triplets : trop pour un sidecar ou `PHAdjustmentData`).
        Limite assumée : le sidecar n'est plus portable seul, il faut aussi le fichier `.cube`.
        Une table absente de la bibliothèque laisse la photo telle quelle, le menu l'affiche
        « (Missing) », et la réimporter sous le même nom rend son rendu à la photo.
      - Bibliothèque : `LUTLibrary` (RenderEngine) garde les `.cube` d'origine dans
        `Application Support/LUTs`, un fichier par table, nom du fichier = nom de la table (même
        principe que les préréglages et les filigranes ; le dossier se complète à la main).
        L'import lit le fichier en entier pour le refuser tout de suite s'il n'est pas utilisable
        (erreur typée, affichée telle quelle) ; réimporter le même fichier ne crée pas de
        doublon, un autre fichier du même nom prend un compteur. Les rendus (canevas, export,
        vignettes, lots) passent tous par `LUTLibrary.shared` : aucun appelant à modifier, et un
        paramètre `luts:` pour les tests. Cache mémoire borné à 64 Mo, dernières tables servies.
      - Format : `.cube` 3D seulement (Resolve, Adobe), avec `DOMAIN_MIN/MAX` et
        `LUT_3D_INPUT_RANGE` (table réajustée sur 0…1), commentaires, titre, BOM, fins de ligne
        Windows. Les LUT 1D sont refusés avec un message clair. Autres formats (`.3dl`, images
        HALD) : à voir si le besoin se présente.
      - Lecture : cible `CubeLUT` du paquet RenderEngine, Swift pur, compilée en `-O` même en
        Debug comme `HealingFill`. Mesuré : table de 65 points (275 000 lignes, 6,6 Mo de texte)
        lue en 14 ms, donnée Core Image comprise 15 ms ; une table de 33 points en 2 ms environ.
        Assez rapide pour lire la table au premier survol, sans tâche de fond. Au-delà de 65
        points, la table est rééchantillonnée à 65 (trilinéaire) : `CIColorCube` accepte 128
        (vérifié sur macOS 27), mais ce serait 34 Mo de flottants par table.
      - Rendu : `CIColorCubeWithColorSpace` en sRGB (les LUT photo sont faits pour des valeurs
        d'affichage), puis `CIMix` avec l'image d'avant pour l'intensité : le mélange reste sur
        le GPU, rien n'est recalculé par mouvement de curseur. Ordre : après le noir et blanc
        (un LUT peut le virer en sépia), avant le grain et la vignette. Mesuré sur GPU à
        24 Mpx, cache de Core Image coupé : 4,5 ms sans LUT, 4,7 ms avec une table de 33 points,
        6,4 ms avec une table de 65 points (dont 2 ms à construire le graphe : Core Image
        relit les 4,4 Mo de la table).
      - Interface : interrupteur, menu local, bouton « … » (importer, montrer dans le Finder,
        supprimer), curseur d'intensité. Le menu est un vrai `NSPopUpButton` plutôt qu'une liste
        maison : son délégué (`menu(_:willHighlight:)`) dit quel élément est survolé, à la souris
        comme aux flèches du clavier, et le canevas montre ce LUT en taille réelle avant tout
        choix (`EditorModel.previewLUT`, hors recette, hors annulation, non observé par les
        vues). Choisir est une seule étape annulable (`chooseLUT`). Bibliothèque vide : un
        bouton « Import LUTs… » à la place du menu. Importer un seul fichier l'applique à la
        photo ; en importer plusieurs les ajoute seulement au menu.
      - Écarté : des vignettes par LUT dans une liste ou un popover. Le survol du menu donne
        l'aperçu en grand, sur la vraie photo, sans rien construire de plus ; à rouvrir si la
        bibliothèque devient trop longue pour un menu (dossiers, recherche, favoris).
      - Vérifié hors écran (sonde) : mise en page de la section dans une colonne de 280 pt, nom
        long tronqué sans élargir la colonne, états vide / choisi / manquant, survol puis choix
        par le délégué. **À vérifier dans l'appli** : l'aperçu pendant que le menu est ouvert
        (le suivi du menu par le système ne se reproduit pas hors écran).
      - Reste : renommer une table, ranger par dossiers, exporter les réglages en LUT
        (inventaire Photomator), glisser-déposer un `.cube` sur la section.
- [x] Persistance : sidecar JSON pour les fichiers, `PHAdjustmentData` pour Photos (29/10/2026).
- [x] Zoom du canevas, demandé par Michaël le 8/11/2026 : curseur dans la barre d'outils, au même
      endroit que celui de la mosaïque, logarithmique sur la plage 0,25–16 du canevas, avec deux
      crans : « adapter » (zoom 1 du renderer) et 100 % (un pixel de la photo par pixel d'écran,
      `CanvasRenderer.actualSizeZoom` = 1 / échelle d'ajustement, calculée de la taille du
      drawable, désormais exposée, et de l'étendue de l'image). Les crans sont des marques sous
      la piste (`Canvas`, alignement vérifié hors écran : demi-largeur du bouton 8 pt) et un
      aimant de ±0,1 doublement (≈ 7 %) dans le setter de la liaison ; pourcentage de la taille
      réelle à côté, largeur fixe. Menu View : Zoom In / Zoom Out agissent sur le canevas quand
      une photo est ouverte (×1,25), sinon sur la mosaïque ; Zoom to Fit (⌘0) et Actual Size (⌘1).
      Tests : `CanvasZoomTests`. Retour de Michaël : le bouton de l'inspecteur doit être seul,
      tout à droite ; la barre d'outils de l'éditeur est désormais construite au même endroit
      (`EditorView`, plus dans `InspectorControls`) pour maîtriser l'ordre, et un
      `ToolbarSpacer(.fixed)` isole le bouton dans sa propre capsule, dans l'éditeur comme dans
      la mosaïque.
      Zoom minimal ramené à « adapter » le 9/11/2026, à la demande de Michaël (plus petit ne
      sert à rien) : `CanvasRenderer.zoomRange` part de 1, ou de 100 % pour une photo plus
      petite que la vue (qu'« adapter » agrandit, sinon Actual Size n'aurait plus d'effet) ; le
      curseur commence donc à « adapter » et n'a plus qu'un cran, 100 %. Revenir à « adapter »
      recentre la photo (`setZoom` remet le décalage à zéro).

Export

- [x] Export unitaire et par lot (format, qualité, taille, métadonnées, profil couleur).
      Conception dans `docs/export.md`. Étape 1 faite le 30/10/2026 : photo seule depuis
      l'éditeur, JPEG/PNG/HEIC/AVIF, qualité, taille par largeur, hauteur ou grand côté, aperçu,
      métadonnées recopiées, réglages mémorisés. WebP absent d'ImageIO en écriture (libwebp plus
      tard si besoin). Étape 2 le même jour : lot depuis la grille (menu contextuel, menu File),
      dossier de destination, noms d'origine avec suffixe numérique, progression, arrêt, échecs
      listés. Fenêtre réorganisée (onglets, aperçu, bande de vignettes) et étape 3, bordure de
      couleur unie, étape 4, filigrane texte ou image, et étape 5, onglet Files (nommage
      séquentiel, écraser ou renommer, métadonnées), étape 6, préréglages d'export, le même
      jour. Reste à valider par Michaël à son retour ; pistes : WebP via libwebp, profondeur
      16 bits, profil couleur autre que sRGB, métadonnées pour les photos de Photos.
      Ordre de l'export par lot, corrigé le 10/11/2026 : la sélection est un `Set`, et les photos
      partaient à l'export dans son ordre arbitraire, différent à chaque fois. Avec un nommage en
      séquence, le même numéro désignait une photo différente d'un export à l'autre. Constaté en
      cherchant un bug signalé par Michaël (« les éditions faites dans Apple Photos ne sont pas
      appliquées à l'export ») qui n'a pas été reproduit : sur ses deux exports de dix photos,
      chaque photo est identique au pixel près d'un export à l'autre et identique à la version
      courante de Photos (sonde temporaire dans l'app, retirée) ; seule la numérotation
      différait (DSCF1875 en 008 puis en 003). `LibrarySource.assets(withIDs:)` rend maintenant
      une sélection dans l'ordre du listage ; la source dossier trouve la rangée d'une photo sans
      parcourir le dossier (`rowsByID`). À retenir sur PhotoKit : pour une photo modifiée dans
      Apple Photos, `requestContentEditingInput` remet le rendu complet
      (`resources/renders/…_1_201_a`), édition incluse, tant que `canHandleAdjustmentData`
      répond non ; le fichier reste lisible après la fin de la session.
- [x] Auteur et copyright à l'export, suggéré par Michaël le 02/12/2026 (« il serait peut-être
      utile de pouvoir rajouter le copyright et l'auteur sur la photo, dans les métadonnées »).
      Deux champs dans l'onglet Files, section Credits (`ExportSettings.credits`,
      `ExportCredits`), mémorisés et portés par les préréglages ; les réglages et préréglages
      enregistrés avant se décodent encore (`init(from:)` avec `decodeIfPresent`).
      `ImageMetadataWriter.settingCredits` écrit TIFF `Artist`/`Copyright` et IPTC
      `By-line`/`Copyright Notice` ; ImageIO en tire lui-même le XMP `dc:creator`/`dc:rights`
      pour PNG, HEIC et AVIF (vérifié à l'exiftool, le JPEG garde l'IPTC). Écrits quelle que soit
      la politique de métadonnées, « Remove all » compris : elle porte sur ce que dit l'original,
      les crédits sont ceux de l'export. Un champ vide laisse ceux de l'original. À retenir :
      relu par `CGImageSourceCopyPropertiesAtIndex`, un bloc TIFF sans modèle d'appareil perd
      son `Artist`, pourtant bien dans l'IFD0 ; le test lit l'auteur dans l'arbre de
      métadonnées (`dc:creator`).
      Le même jour, à la demande de Michaël (« mets un nom et un copyright par défaut dans
      Settings ») : section Credits de Settings, dans un onglet Export à côté de General (demandé
      ensuite par Michaël : « peut-être mettre ces paramètres dans une rubrique concernant
      l'export »), clés `defaultAuthor` et `defaultCopyright`
      (`DefaultCredits`, EditorKit, lues aussi par `@AppStorage`). Un champ vide de la fenêtre
      d'export prend la valeur de Settings au moment d'écrire (`ExportCredits.filling(from:)`),
      sans la recopier dans les réglages ni les préréglages, et la montre en texte d'invite. Le
      glisser-déposer et le partage les écrivent dans le JPEG rendu (`OutgoingPhotoFile`) ; une
      photo sans édition part toujours comme son original, octet pour octet (choix du
      30/11/2026), puis, accepté par Michaël le même jour (« ça me va », sans option à ajouter),
      avec les crédits écrits autour de ses données d'image intactes :
      `ImageMetadataWriter.writeCredits`, par `CGImageDestinationCopyImageSource` dans un fichier
      temporaire qui remplace la copie (jamais le fichier de la bibliothèque). Pixels vérifiés
      identiques (empreinte d'exiftool et décodage dans les tests), rien d'autre de perdu (GPS,
      dates, objectif, mots-clés, orientation). JPEG et HEIC seulement : ImageIO refuse l'AVIF,
      et dans un PNG ou un TIFF il laisse l'`Artist` ou le `Copyright` EXIF d'avant, le fichier
      se contredirait ; ceux-là partent tels quels, comme sans crédits. Pièges d'ImageIO trouvés
      en route : fusionner (`kCGImageDestinationMergeMetadata`) laisse l'`Artist` EXIF d'un
      HEIC ; `CGImageMetadataSetValueMatchingImageProperty` sur l'`Artist` et un `dc:creator`
      fait de tags font planter l'écriture HEIC (copie d'éléments non copiables) ; une valeur
      posée sur le `dc:rights` existant garde son type de texte multilingue et plante aussi.
      D'où : copie des métadonnées du fichier, chaque tag retiré puis reposé par son chemin XMP,
      `dc:creator` en liste ordonnée de chaînes, écriture sans fusion.
      Panneau Info (demandé par Michaël après qu'il a cherché les crédits d'un export sans les
      trouver, ils y étaient : Aperçu ne les montre qu'aux onglets TIFF et IPTC) : lignes Author
      et Copyright, grille et éditeur (`ImageMetadata.author`, `copyright`, `InfoSummary`).
      Lus dans le TIFF, sinon dans l'IPTC : ImageIO laisse hors de ses propriétés l'`Artist`
      d'un JPEG sans marque d'appareil, et remplit le `By-line` d'un PNG ou d'un HEIC depuis
      son XMP ; ainsi chaque export se relit, quel que soit son format, sans lecture de plus
      pendant l'indexation.
      Interrupteur « Add Author and Copyright » dans la section Credits de l'export, demandé par
      Michaël (« un toggle pour dire qu'on ne veut pas mettre d'auteur et de copyright dans la
      fenêtre d'export […] puisque c'est ce qu'on a déjà pour le watermark »), préféré à un
      bouton qui viderait les champs : sans lui, un champ vide prend toujours la valeur de
      Settings. Éteint, l'export n'ajoute rien, ni ses crédits ni ceux de Settings ; ceux de
      l'original suivent le choix Metadata. `ExportCredits.isEnabled`, gardé par `filling(from:)`
      et porté par les préréglages ; les crédits enregistrés avant se décodent allumés. Éteint,
      les champs sont masqués plutôt que désactivés, à la demande de Michaël (« ne pas afficher
      les informations lorsque le toggle est en off ») : les valeurs de Settings s'y affichent
      en texte d'invite, déjà gris, et un champ désactivé ne se distinguait pas (un `Form`
      groupé grise la valeur d'un contrôle désactivé, jamais son libellé). Les onglets Frame et
      Watermark gardent leurs réglages visibles et désactivés (curseurs et menus pâlissent
      nettement, et on prépare un cadre avant de l'allumer) ; leurs libellés passent en gris
      tertiaire (`dimmedWhenDisabled()`), accepté par Michaël « si ça rentre dans la charte
      d'Apple » : la page Labels du HIG réserve `tertiaryLabelColor` au « texte qui décrit un
      élément ou un comportement indisponible ». Règle ajoutée à `AGENTS.md`.
      La sonde hors écran rend en noir l'invite de tout champ texte d'un `Form` sauf le premier,
      quel que soit son texte : artefact de capture, à vérifier dans l'app.
- [x] Glisser-déposer hors de Qaama depuis la grille (Finder, WhatsApp, Mail…), demandé par
      Michaël le 30/11/2026 (« Photos colle la photo modifiée »). Chaque photo glissée
      (`DraggedPhoto`) porte deux représentations : son identifiant (`PhotoDrag`, pour les
      albums de la barre latérale, comme avant) et un JPEG de son édition, rendu seulement quand
      l'appli qui reçoit le demande (`DraggedPhotoFile` : pipeline d'export, taille d'origine,
      qualité 92 %, métadonnées et corrections de date et de lieu gardées, nom d'origine, un
      dossier temporaire par fichier, purgé au-delà d'une heure). Réglages fixes plutôt que ceux
      de la fenêtre d'export, qui peuvent porter un cadre, un filigrane ou une taille réduite.
      Sans édition, l'original tel quel, comme Photos (choix de Michaël : « il vaut mieux faire
      comme Photos, donc garder l'original ») : `LibrarySource.writeOriginal` copie le fichier
      d'un dossier (le RAW d'une paire), écrit la ressource `.photo` de Photos (le JPEG d'une
      paire RAW + JPEG), téléchargée d'iCloud au besoin. Avec une édition (`hasEdit`, qui couvre
      aussi une retouche faite dans Photos), le JPEG rendu ; vérifié par Michaël dans Photos : un
      RAW modifié glissé arrive en JPEG, modifications comprises, et un RAW non modifié aussi :
      un RAW part donc toujours rendu (`isRAW`), développé par défaut sans édition. Type annoncé `.image` et non
      JPEG, puisqu'un original peut être HEIC ou RAW. Plusieurs photos : API de conteneur de SwiftUI (`dragContainer` sur la grille,
      `draggable(containerItemID:)` par cellule, `dragContainerSelection`) ; `.draggable` seul
      ne porte qu'un élément, donc un seul fichier. Conséquence : dans un dossier, un glisser
      parti d'une photo la déplace au lieu de tracer le rectangle de sélection (comme dans
      Photos) ; seul un appareil, dont les photos ne se glissent pas, le garde. Les photos d'un
      appareil ne sortent pas encore par glisser (`editingInput` n'y existe pas).
- [x] Partage système, demandé par Michaël le 30/11/2026 (« un menu de partage (natif) + une
      entrée File › Share », capture du bouton de Photos à l'appui) : `ShareLink` dans la barre
      d'outils de la grille et de l'éditeur (même capsule que Rotate Left, comme Photos) et dans
      le menu File. Mêmes éléments que le glisser (renommés `OutgoingPhoto` et
      `OutgoingPhotoFile`) ; l'aperçu de la feuille est une vignette chargée à la demande (`PhotoThumbnail`).
      Depuis l'éditeur, l'édition à l'écran, enregistrée ou non, comme l'export. Rien n'est
      cherché dans la source à la construction des éléments, refaite à chaque mise à jour : la
      photo l'est quand le fichier ou l'aperçu est demandé.
      Bug vu par Michaël au premier essai : le Finder recevait un fichier « Qaama photos » de
      62 octets, le JSON de l'identifiant interne, première représentation qu'il savait écrire.
      Cette représentation est maintenant `.visibility(.ownProcess)`, après le fichier. Second
      essai : le bon contenu (le HEIC), mais nommé « image », sans extension : le Finder nomme le
      fichier promis avant qu'il existe, d'après le type annoncé. Le nom est maintenant donné au
      début du glisser (`suggestedFileName`, `LibrarySource.originalFileName`, extension `.jpg`
      quand la photo part rendue) ; pour Photos il vient de sa base, sur l'acteur principal,
      durée journalisée (« Drag of N photos prepared in… ») pour juger les grosses sélections.
      Puis, vu par Michaël : « Not responding » en quittant après un glisser. Échantillon
      (`sample`) : le fil principal attend dans `CFPasteboardResolveAllPromisedData`, appelé par
      `-[NSApplication terminate:]`, qui réclame toutes les promesses restées sur le
      presse-papiers du glisser ; elles s'écrivent sur l'acteur principal, qui ne tourne plus.
      `AppTermination` (délégué d'application, seul AppKit du correctif) vide ce presse-papiers
      dans `applicationShouldTerminate`. À retenir : toute représentation paresseuse qui passe
      par l'acteur principal doit être retirée avant la fin de l'appli.
- [x] Glisser la photo ouverte hors de l'éditeur, demandé par Michaël le 30/11/2026 (« si on
      est en zoom "fit" sur une image ouverte, pouvoir la glisser déposer à l'extérieur de
      l'application comme depuis la mosaïque ») : au zoom Fit ou en dessous, où il n'y a rien à
      déplacer, une surface transparente posée sur la photo seule (pas le noir autour) porte un
      `.draggable` de `OutgoingPhoto.dragged(editing:)`, l'édition à l'écran comme le partage,
      nommée dès le début (`OutgoingPhotoFile.fileName(for: EditorModel)`, `.jpg` dès qu'une
      édition non enregistrée existe). Le glisser de panoramique est coupé pendant ce temps
      (`including: .subviews`). La surface vit dans un `overlay` pour que la vue Metal garde son
      identité. Vu par Michaël au premier essai : une fois zoomé, glisser lançait encore la sortie
      de la photo au lieu du panoramique, alors que la surface n'était posée qu'en Fit. Elle est
      maintenant toujours là et ne reçoit les clics qu'en Fit (`allowsHitTesting`) ; le départ
      d'un glisser est journalisé avec le zoom. Image du glisser : ce que montre le canevas réduit à 256 pt
      (`CanvasRenderer.snapshot`), rendu au départ du glisser.
- [x] Déplacer la photo zoomée à deux doigts sur le trackpad, demandé par Michaël le 30/11/2026
      (« lorsque l'image est zoomée, activer le déplacement de la photo avec les deux doigts sur
      le trackpad ») : SwiftUI n'a pas de geste pour la molette, donc la vue Metal est posée dans
      une `NSView` de l'appli (`CanvasScrollView`) qui reçoit `scrollWheel` par la chaîne des
      répondeurs et appelle `CanvasRenderer.pan(by:)`, sans effet en Fit. Les écarts suivent déjà
      le sens de défilement choisi par l'utilisateur ; une molette de souris compte en lignes
      (10 points par ligne). Sans effet d'abord sous les calques de retouche, de masque et de la
      pipette, des vues SwiftUI qui prennent les événements avant elle ; signalé par Michaël le
      30/12/2026 pour la retouche (« le défilement (horizontal / vertical) de la photo avec les 2
      doigts sur le trackpad ne fonctionne pas ») et corrigé pour les trois : `canvasScrollPan`
      pose sur le calque une `NSView` que `hitTest` ne montre qu'aux événements de défilement
      (derrière le calque, elle ne reçoit rien : vérifié par une sonde). Pas sous le recadrage.
      Confirmé par Michaël en retouche ; à sa demande, le pincement (`canvasPinchZoom`) marche
      aussi sous le calque des masques, le seul des trois à ne pas l'avoir.
      Puis, vu par Michaël : « on peut aller trop loin en dehors du cadre, au point que la photo
      soit complètement en dehors […] il faudra peut-être limiter ça au bord de la photo ». Le
      décalage est maintenant borné dans `CanvasRenderer.panOffset` lui-même, quel que soit qui le
      règle (glisser, défilement, Option-glisser du pinceau) : un bord de la photo ne rentre jamais
      dans la vue sur un axe où elle la dépasse, et elle reste centrée sur un axe où elle est plus
      petite. Recalculé quand le zoom, l'image (un recadrage change sa forme) ou la vue changent.
- [x] Export Unmodified Original (⌥⇧⌘E, comme Photos), le 30/11/2026. Michaël a relevé que
      Photomator glisse le RAW d'une photo non modifiée et le JPEG d'une modifiée ; arbitrage :
      le glisser et le partage restent comme Photos (un RAW part toujours en JPEG, ce qu'on voit
      et ce qu'une messagerie lit), et l'original sort par cette commande, « une fonction que je
      voulais faire ». `LibrarySource.writeOriginalFiles` donne tous les fichiers d'une photo :
      les deux d'une paire (dossier : `imageFiles(of:)`, sans le sidecar ; Photos : ressources
      `.photo` et `.alternatePhoto`, téléchargées d'iCloud au besoin). `OriginalExportModel`
      (EditorKit) les écrit d'abord dans un dossier temporaire puis les déplace sous des noms
      libres, numérotés pareil pour les fichiers d'une paire. Panneau de dossier sur une vue à
      part : son libellé (« Export ») et son message gagneraient sinon l'import de LUT de
      l'éditeur. Pas d'annulation à enregistrer : rien ne change dans la bibliothèque.
- [ ] Enregistrement dans Photos ou dans un dossier.
- [x] Plus de boutons Save et Close dans l'éditeur, demandé par Michaël le 30/11/2026 (« ne plus
      avoir le bouton Save / Close. Les changements doivent s'appliquer directement sur
      l'image »), comme Photomator et Photos. `EditorModel` enregistre lui-même chaque
      changement validé (`commitChange`, annuler, rétablir) une seconde après le dernier
      (`autosaveDelay`) : quelques crans au clavier ne font qu'une écriture, et le rendu pleine
      taille pour Photos ne dispute pas le GPU au canevas pendant qu'on règle. Ce qui est écrit
      est le dernier point d'annulation (`checkpoint`), jamais l'état d'un curseur en cours de
      glisser. Une seule sauvegarde à la fois (`saveChanges()`, sans effet si tout est déjà
      écrit). Fermer le modèle (photo suivante, retour à la grille, album ouvert depuis Info)
      écrit ce qui reste avant de rendre l'entrée d'édition à la source ; `EditorSession` attend
      cette écriture avant de relire la photo (aller-retour rapide aux flèches) ou de la libérer.
      Supprimer la photo ouverte attend aussi son écriture : elle part à la Corbeille avec, et
      en revient avec. La question « Save the changes to this photo? » disparaît
      (`UnsavedChangesPrompt`), `isBusy` aussi : rien ne bloque plus la navigation. Échap reste
      le retour à la grille, porté par le bouton Back de la barre d'outils. Le bouton Reset de
      l'inspecteur reste le moyen de tout défaire. Une erreur d'écriture s'affiche en rouge dans
      la barre du bas ; le changement suivant réessaie.
      - Quitter l'appli, demandé par Michaël le 30/11/2026 (« gère aussi la sauvegarde avant
        de quitter l'appli ») : `EditorSaves` (EditorKit) tient une référence faible de chaque
        `EditorModel` en vie, ouvert ou fermé dont la dernière écriture tourne encore.
        `AppTermination.applicationShouldTerminate` répond `.terminateLater` s'il reste un
        changement à écrire (`needsSaving` : validé et pas encore écrit, ou en cours), lance
        `saveAll()` et quitte une fois tout écrit, ou au bout de 20 s si une écriture traîne (un
        original encore en route depuis iCloud). Pendant cette attente, la boucle principale
        continue de vider la file principale : l'acteur principal fait tourner les écritures et
        les retours de PhotoKit.
- [x] Plus de bouton Export… dans la barre du bas de l'éditeur, demandé par Michaël le
      30/11/2026 (« je pense qu'il n'a pas vraiment sa place là ») : l'export de la photo
      ouverte passe par File › Export… (⇧⌘E), comme depuis la grille.
- [x] Plus de mesures de temps à l'écran, demandé par Michaël le 30/11/2026 (« on peut
      supprimer le debug à l'écran des temps de render ») : ni « render … ms » dans la barre du
      bas de l'éditeur, ni « listed in … » dans le sous-titre de la fenêtre. Les propriétés qui
      ne servaient qu'à elles partent avec (`LibrarySource.lastLoadDuration`,
      `CanvasRenderer.lastRenderDuration`, qui changeait à chaque image) ; les durées restent dans
      le journal OSLog, le scan d'un dossier y compris (« Scanned … in … »).
- [x] Plus de barre du bas dans l'éditeur, demandé par Michaël le 02/12/2026 (« afin
      d'uniformiser la barre latérale d'information, est-ce que ça vaudra le coup de supprimer
      la barre qui se situe en bas d'une photo ouverte ») : la date et la taille y doublaient
      l'onglet Info ; la note, le drapeau et les mots-clés passent dans l'onglet Info, au même
      endroit que dans le panneau Info de la grille (`DecisionsSection`, partagée par les deux).
      Ne plus les voir depuis l'onglet Adjustments est accepté (« je pense que c'est pas gênant »),
      les raccourcis 0–5, P, X, U restent. La pastille RAW part : le nom de fichier de l'onglet
      Info était sans extension dans l'éditeur.
      - Compare passe dans la barre d'outils, à côté de Share et Rotate (« je le verrais quand
        même dans la partie du haut »), toujours à maintenir. Le maintien sur un bouton de barre
        d'outils n'est pas vérifiable dans la sonde : à vérifier dans l'appli.
      - Les erreurs : Michaël proposait une notification du système ; le HIG dit le contraire
        (« Use an alert — not a notification — to display an error message », et une
        notification ne s'affiche pas quand l'appli est au premier plan). Une alerte, essayée,
        n'a pas plu (« trouver une autre idée pour afficher l'erreur »). Retenu : un triangle
        d'avertissement dans la barre d'outils, dans un groupe à lui à gauche du zoom, qui
        rebondit en apparaissant (`symbolEffect(.bounce)`) ; un clic ouvre une bulle avec le
        message et Dismiss (`EditorErrorButton`). Rien ne bloque, et il se voit quel que soit
        l'onglet, inspecteur masqué compris. `statusMessage` devient `errorMessage`, gardé
        jusqu'à `dismissError()` (une écriture réussie ne le retire plus sous les yeux) ; une
        photo qui n'a pas pu s'ouvrir le dit à sa place sur le canevas
        (`ContentUnavailableView`). Vérifié par une sonde hors écran (rendu de la barre et de
        la bulle), pas dans l'appli. Limite connue, déjà là avant : l'échec de l'écriture d'une
        photo quittée (flèches, retour à la grille) reste dans son modèle fermé, sans signe.
      - Suite demandée par Michaël le même jour : « afficher le bouton "Compare" uniquement
        s'il y a eu une modification », « afficher le nom du fichier avec extension »,
        « ajouter "View original" dans le menu. Pour la touche, voir ce que proposent d'autres
        logiciels peut-être ? ». Compare n'apparaît que si la recette change quelque chose
        (`EditorModel.isEdited`, posé seulement quand il bascule, pour que la barre d'outils ne
        soit pas réévaluée à chaque position d'un curseur). Le nom vient de
        `LibrarySource.originalFileName(for:)` à l'ouverture (`EditorModel.fileName`), et
        `baseName` en découle : pour Photos, l'entrée d'édition peut pointer une copie sous un
        autre nom. Touche : Photos montre l'original tant que M est maintenue (Ctrl-M sans le
        recadrage) ; Lightroom Classic bascule avec `\`, peu commode sur un clavier français ;
        Photomator ne donne pas de touche sur Mac dans sa page d'aide (comparaison scindée par
        ⌥-clic sur le bouton). Retenu : M maintenue, comme Photos. View › Show Original
        (bascule cochée) prend l'appui ; un élément de menu ne voit pas le relâchement, lu par
        un moniteur local d'événements `keyUp` (`ShowOriginalKey`), qui ne retient rien ; les
        répétitions de la touche sont ignorées, sinon l'image clignote. Choisi à la souris,
        l'original reste jusqu'au choix suivant. Non vérifié dans l'appli.
      - Pastille RAW à côté du nom du fichier, demandée par Michaël (« pour bien voir qu'on est
        sur le fichier RAW ») : `RAWBadge` dans la ligne File d'`InfoPanel`, donc dans la grille
        et dans l'éditeur ; dans l'éditeur, d'après ce qui a été décodé
        (`SourceImage.isRAW`). Sonde hors écran, clair et sombre : sans priorité, un nom court
        était tronqué (« DSCF123… ») pour faire place à la pastille ; le nom passe en premier.
      - Benchmark des vues `editor` sur machine chargée (charge 5 à 7) : tout bouge de +40 à
        +200 %, `editor/model-only` compris, que le changement ne touche pas ; non concluant,
        à refaire au calme. Rien de ce que lit un curseur n'a changé.
- [x] Plus d'Undo / Redo / Reset en bas des ajustements, demandé par Michaël le 16/12/2026
      (« Pour les ajustements je pense que Undo / Redo en bas ne servent à rien. Pour Reset, il
      faudrait peut-être le placer ailleurs. Et faudrait-il un "Revert to original" quelque part
      dans l'interface ? »). Constat en lisant le code : ce Reset remettait la recette à zéro,
      recadrage, retouches et masques compris, sous le nom d'annulation « Revert to Original » ;
      placé dans l'onglet Ajustements, rien ne le disait. Undo et Redo doublaient ⌘Z / ⇧⌘Z.
      Proposition acceptée (« Oui pour tes 3 points. Ajouter le "Reset Adjustments". Pas besoin
      du revert to original par lot. ») :
      - Image › Revert to Original (`EditorModel.revertToOriginal()`) : tout part, une étape
        d'annulation ; dans l'éditeur seulement (pas de commande sur la sélection de la grille).
      - Image › Adjustments › Reset Adjustments (`resetAdjustments()`,
        `EditRecipe.withoutAdjustments`) : les réglages de toutes les couches et les masques
        partent, le recadrage et les retouches restent (les masques sont dans l'onglet
        Ajustements, d'où ce choix). Les deux aussi dans le menu contextuel de la photo, listés
        seulement quand ils ont un effet (`InspectorState.isIdentity`, `hasAdjustments`).
      - Pas d'alerte de confirmation : tout s'annule, et le HIG la déconseille dans ce cas.
      - Puis, sur une capture de Photomator (« peut être ajouter le petit bouton "revert"
        (reset) pour chaque bloc d'ajustement ») : une flèche de retour à gauche de
        l'interrupteur de chaque carte (`SectionSwitch`, `reset:`), affichée seulement quand la
        carte contient quelque chose (`AdjustmentPart`, `AdjustmentSet.isUntouched`,
        `reset(_:)`) ; elle ramène la carte à son état de départ (valeurs absentes, interrupteur
        de groupe allumé ; noir et blanc, LUT et vignette éteints et oubliés), sur la couche en
        cours d'édition, sous le nom « Reset Curves », etc. L'état « touchée » vient
        d'`InspectorState.touched` (un masque de bits, comme les interrupteurs), qui ne change
        pas pendant un glissé : une carte n'est pas reconstruite à chaque position de curseur.
      - Vérifié : tests (EditModel, EditorKit, `editor-display` du benchmark des vues). Pas vu :
        le clic sur la flèche et les menus dans l'appli.

Qualité

- [ ] Tests unitaires `EditModel`/`RenderEngine` (rendu de référence par image
      golden), tests de la couche bibliothèque sur un dossier de fixtures.
- [ ] Journalisation `OSLog`, mesures de performance (Instruments).

Interface

- [ ] Revue générale de l'interface une fois les fonctions du MVP en place (demandé par
      Michaël le 30/10/2026) : histogramme, inspecteur, barre du bas, grille, barre latérale.
      Commencée le 5/11/2026 : inspecteur en trois onglets à icônes (Info, Crop & Straighten,
      Adjustments), placés dans la barre d'outils de la fenêtre au-dessus de la colonne : un
      `Picker` segmenté y est dessiné par macOS en capsule Liquid Glass, alors que dans la
      colonne il reste tassé (SwiftUI n'étire pas les segments à icône) ; vérifié par rendu
      hors écran d'une fenêtre sonde. L'onglet Crop est l'outil de recadrage lui-même (y entrer cadre l'image, en
      sortir applique), le modèle restant la source de vérité du mode. L'invite de nom de
      préréglage est attachée à la vue de l'éditeur pour répondre au menu Image quel que soit
      l'onglet, colonne masquée comprise. Bouton et menu View › Hide Inspector (⌥⌘I) pour
      masquer la colonne. Piège rencontré : des modificateurs posés sur un `Group` autour d'un
      `switch` sont appliqués à chaque branche, donc `onAppear` se redéclenche et `onChange` ne
      voit jamais la transition ; l'onglet Crop ne faisait rien. Les commandes de l'inspecteur
      (onglets, touche C, lien avec le mode recadrage) vivent dans un modificateur de la vue de
      l'éditeur, pas dans la colonne, pour fonctionner aussi quand elle est masquée.
      Mesure du 5/11/2026 : réafficher la colonne sur l'onglet Adjustments bloque le fil
      principal 145 à 170 ms en Debug (37 ms pour la masquer), le temps que SwiftUI reconstruise
      le formulaire (une quarantaine de curseurs, courbes, masques) ; le redimensionnement du
      canevas et l'histogramme n'y sont pour rien. Avec le panneau Info, léger, il reste 75 ms :
      coût fixe (barre d'outils, mise en page, redimensionnement du canevas). Corrigé le même
      jour : la colonne masquée reste vivante, rognée hors de la vue (réaffichage 66 à 78 ms,
      soit le seul coût fixe). Sur demande de Michaël, elle n'est construite que si elle a été
      affichée pour cette photo, et seulement 200 ms après l'apparition de la photo : naviguer
      vite d'une photo à l'autre ne paie jamais le formulaire. Navigation aux flèches gauche et
      droite dans l'ordre de la grille (`LibrarySource.neighbor(of:offset:)`), avec invite
      Save / Discard / Cancel s'il y a des modifications non enregistrées ; journal « Opened …
      in … ms » par photo. Mesure en maintenant la flèche (répétition clavier à 30 ms) : une
      photo toutes les 135 à 165 ms pour 35 à 50 ms d'ouverture, le reste étant la recréation de
      la vue, du canevas Metal et de son `CIContext` à chaque photo. Corrigé le même jour par
      `EditorSession` (EditorKit) : la session garde le canevas et la vue, et ne remplace que
      l'`EditorModel` de la photo (un modèle par photo, donc aucun état hérité). Un modèle fermé
      lâche le canevas et ne dessine plus, même si son ouverture ou ses masques finissent après
      coup. Le canevas garde la photo précédente jusqu'au décodage de la suivante, et
      l'indicateur de chargement n'apparaît qu'après 300 ms. Journal « Showed … ms after it was
      asked for » par photo. Mesure après coup : photo à l'écran 31 à 47 ms après la touche
      colonne masquée, 85 à 135 ms colonne affichée, les 60 ms d'écart étant le remplissage du
      formulaire avec les valeurs de la nouvelle photo. (L'intervalle de 150 ms entre photos pris
      d'abord pour une limite de l'app était le rythme d'appui de Michaël : la mesure « avant »
      n'était pas comparable.) D'où le gel du panneau : il suit avec 200 ms de retard, grisé
      (opacité, pas `disabled`, qui redessinerait tous les contrôles) tant qu'il montre encore
      la photo précédente. Préchargement des voisines : à décider après mesure sur des RAW,
      le coût mémoire d'une image décodée (environ 200 Mo pour 24 Mpx) n'étant pas justifié
      pour des JPEG affichés en 36 ms. Gel du panneau mesuré : JPEG à l'écran en 44 à 91 ms
      colonne affichée (85 à 135 avant). RAW de la photothèque Photos (26 Mpx) : environ 400 ms
      ressentis, soit 85 à 150 ms d'ouverture (PhotoKit, `CIRAWFilter`) puis le dématriçage au
      premier rendu ; le journal sous-estimait ce second temps (il prenait pour première image
      un redessin de la photo précédente) et attend désormais l'image réellement présentée
      (`CanvasRenderer.presentedImage`). Piste pour les RAW, à valider par une mesure sur un
      vrai fichier : affichage en deux temps, d'abord un décodage rapide à échelle réduite
      (`CIRAWFilter.isDraftModeEnabled`, `scaleFactor`) par le même moteur donc sans saut de
      couleur, puis la pleine résolution une fois la photo stabilisée ; et préparation des deux
      voisines (entrée d'édition, décodage réduit) après stabilisation, annulée si on repart.
      Fait le 5/11/2026, après mesure sur trois RAF publics de X-T4 (26 Mpx, raw.pixls.us) dans
      un contexte Core Image configuré comme celui du canevas : création du `CIRAWFilter` 50 ms ;
      décodage complet 210 à 520 ms ; brouillon à demi-échelle 100 à 140 ms (un quart n'apporte
      rien, le JPEG embarqué non plus : 100 à 120 ms et un autre rendu) ; une même instance du
      filtre donne les deux images, de couleur identique. Le cache des intermédiaires ne ressert
      un décodage que pour le même objet `CIImage` (un nouveau filtre sur le même fichier
      redécode), d'où la nécessité de garder et de transmettre l'image préparée ; un pré-rendu
      hors écran dans une texture de 256 px suffit à le remplir (affichage ensuite en 12 ms) ; une
      image pleine et trois brouillons y tiennent ensemble et l'empreinte se stabilise (environ
      3 Go avec un RAW ouvert, comme avant). Mise en œuvre : `SourceImage.draft` (brouillon
      étiré à l'étendue de l'image pleine, donc transparent pour le pipeline et les masques),
      `PreparedPhoto` (tout ce que lit `open()`, réutilisable), `EditorSession` qui, une fois la
      photo stabilisée (200 ms), passe en pleine résolution, met à jour le panneau puis lit les
      deux voisines et décode leur brouillon (`CanvasRenderer.warm`). La session possède les
      entrées d'édition lues en avance et les rend à la source ; la photo qu'on vient de quitter
      est toujours relue (elle a pu être modifiée). Effet à surveiller : dans Photos, lire une
      voisine en avance télécharge son original s'il n'est que dans iCloud.
      Mesures sur les RAF compressés de Michaël (X-Trans 26 Mpx, 25 Mo), par le vrai chemin de
      code : avant, 440 à 670 ms jusqu'à l'écran (ouverture 100 ms, première image 340 à 570) ;
      photo non préparée, environ 250 à 350 ms (ouverture 62 ms, brouillon 180 à 290 ms, soit
      60 % d'un décodage complet : la décompression CPU domine, l'échelle n'y change rien) ;
      voisine lue en avance, 17 à 47 ms. Préparer une voisine coûte 60 ms plus 170 à 390 ms de
      décodage en arrière-plan ; à priorité `utility` ce décodage passait sur les cœurs économes
      (500 à 990 ms), d'où la priorité `userInitiated` : c'est l'ordre des opérations qui
      protège la photo affichée, pas la priorité. Après le brouillon, la pleine résolution ne
      demande que 150 ms de plus quand elle suit de près : le deux temps ne coûte rien au total.
      Les mesures varient du simple au triple selon la charge mémoire de la machine. La voisine
      dans le sens de la marche est lue en premier. Ordre retenu, celui demandé par Michaël :
      pleine résolution de la photo affichée, puis voisines ; l'inverse rendrait la voisine
      prête 300 ms plus tôt, à essayer si la navigation à une photo par demi-seconde accroche.
      Correction après la navigation de Michaël : les voisines préparées s'affichaient en 55 à
      160 ms au lieu de 20. Reproduit hors app : le cache d'intermédiaires de Core Image évince
      les brouillons décodés en avance dès que quelques images pleines (200 Mo chacune) le
      remplissent, sans ordre prévisible (42 ms ou 640 ms pour le même pas). On ne s'y fie donc
      plus pour les voisines : `CanvasRenderer.rasterized` décode leur brouillon dans un
      `CVPixelBuffer` demi-flottant (52 Mo, espace de travail linéaire étendu, valeurs au-delà
      du blanc conservées) que la session garde avec la photo préparée. Résultat sur les mêmes
      scénarios : 2 à 30 ms dans tous les cas. Le brouillon de la photo affichée, utilisé tout
      de suite, passe toujours par le cache.
      Confirmé dans l'app par le journal : voisine prête affichée en 30 à 53 ms (96 ms si on
      arrive pendant son décodage), RAW non préparé en 250 à 400 ms avec deux pointes à 570,
      pleine résolution 200 à 450 ms après stabilisation, lecture en avance 200 à 270 ms par
      voisine.
      Restent : le changement d'onglet reconstruit encore le formulaire ; le bouton Close
      abandonne toujours les modifications sans prévenir.
      Mémoire de l'éditeur mesurée le 25/11/2026 (question de Michaël : 460 Mo au repos, « des
      pics à plus de 2 Go »). Au repos, rien à reprendre : 324 Mo de tas, dont une centaine pour
      les tampons du listage PhotoKit des 74 000 photos, et moins de 50 Mo d'images. Les pics
      sont des surfaces de travail de Core Image, demi-flottantes, une par étape et par tuile
      (100 Mo la demi-image de 26 Mpx) : 1,8 Go sur un HEIC de 12 Mpx, 4,7 Go dans l'app à
      l'ouverture d'un RAW de 26 Mpx (16 Go de RAM, swap déjà entamé). Core Image les rend de
      lui-même après environ 3 s sans rendu, d'où les dents de scie. Rejoué hors app sur trois
      RAF publics de X-T4 (raw.pixls.us), texture de 2800 px, un processus par variante :
      contexte actuel, 1,4 Go après le brouillon, 3,5 Go après la pleine résolution, 4,5 Go au
      plus haut, curseur 13 ms. Aucun réglage du contexte n'y change grand-chose : `memoryTarget`
      (1024, 512, 128 Mo) 3,9 à 4,5 Go ; `clearCaches()` sans effet immédiat ; `cacheIntermediates`
      coupé 4,1 Go et curseur masqué à 31 ms au lieu de 6 ; contexte à part pour les voisines
      4,6 Go. Leçon : ce n'est pas le cache des intermédiaires qui pèse, c'est le rendu en
      pleine taille lui-même, brouillon compris (étiré à l'étendue de l'image pleine, le pipeline
      le traite à 26 Mpx). Seule piste qui paie, mesurée comme borne haute : donner au pipeline
      une image à la taille de l'écran (pixels du brouillon décodés une fois dans un tampon à
      nous, sans étirement) tant que le zoom ne dépasse pas l'ajusté : 1,0 à 1,4 Go au plus
      haut, curseur 4 ms au lieu de 13. Pas fait : chantier, les filtres dont le rayon est en
      pixels, les masques et les retouches doivent suivre l'échelle, et la pleine taille reste
      nécessaire au zoom et à l'export. Outils : `footprint`, `vmmap`, `heap` ; `heap` et
      `malloc_history` suspendent l'app le temps de leur analyse (une minute de « Not
      responding » pendant la capture).
      Avis de Michaël sur l'image à la taille de l'écran : « c'est peut-être une bonne idée. À
      voir peut-être comment font les autres éditeurs ? » Regardé le même jour. Photomator, en
      boîte noire (`footprint`, `vmmap` sur le processus, un RAW de 26 Mpx ouvert) : 1,3 Go,
      maximum du processus 3,0 Go (Michaël y avait vu 280 Mo en mosaïque et une pointe à
      1,43 Go) ; mêmes surfaces du moteur RAW d'Apple que chez nous, dont une de 1560×1040,
      soit le quart de l'échelle, et l'image tenue ensuite dans des textures Metal (460 Mo).
      LightCraft (MIT ou Apache 2.0, `crates/engine/src/media/source.rs` et
      `crates/pipeline/src/lib.rs`) : trois niveaux de source, 512 px, 2560 px et l'original,
      le plus petit qui sert la taille demandée compte tenu du recadrage ; tous les paramètres
      spatiaux exprimés par rapport au grand côté de l'image, le débruitage dimensionné dans
      les pixels de l'original, pour qu'un aperçu ressemble au rendu plein réduit.
      Inventaire fait le même jour, à la demande de Michaël, de ce qui dépend de la taille de
      l'image donnée au pipeline. Suit déjà la taille (rien à faire) : tout ce qui est par
      pixel (balance, exposition, courbes, contraste, couleur, mélangeur, noir et blanc, LUT),
      le voile (analyse à 512 px), texture et clarté (fractions du grand côté, planchers de 0,6
      et 1 px), le vignettage, la géométrie, les masques (dégradés en coordonnées unitaires,
      adoucissement en fraction, pinceau peint à 1024 px, modèles analysés à 1024 px). En
      pixels fixes, à multiplier par l'échelle de la source : rayon de 8 px de
      `CIHighlightShadowAdjust`, netteté (masque flou de 1,5 px, flou jusqu'à 2 px), grain
      (maille de 1,6 px), lissage des couleurs du débruitage hors RAW (8 px). Sans équivalent
      à échelle réduite : le débruitage de luminance (`CINoiseReduction`) et la netteté fine,
      justes à 100 % seulement, comme partout ailleurs. Plus délicat : le débruitage RAW (le
      moteur d'Apple redécode, il faudrait le lui demander à l'échelle de l'aperçu) et le
      remplissage des retouches, calculé sur les pixels de l'original (marges et croissance en
      pixels). Plomberie : `SourceImage.draft` étire le brouillon à la taille pleine (c'est ce
      qu'il faut défaire), `CanvasRenderer` tire zoom réel, bornes de zoom et rectangle de
      l'image de `image.extent`, les images qui ne sont pas des RAW n'ont pas de brouillon,
      et rien ne dit au pipeline à quelle échelle est sa source. Export, enregistrement dans
      Photos et `PreviewCache` restent en pleine taille.
      Fait le 25/11/2026 sur un premier périmètre, accord de Michaël : « oui, pars sur ce
      premier périmètre » (tout sauf retouches et débruitage, qui gardent la pleine taille).
      Mesure préalable sur les trois RAF, pour savoir quelle image réduite peut rester à
      l'écran : décodage à demi-échelle sans le mode brouillon 230 à 340 ms et 0,7 Go ; avec
      le mode brouillon 290 à 510 ms, 0,7 Go ; décodage plein puis réduction 250 à 450 ms et
      1,5 Go. Écart moyen avec le décodage plein réduit : 1,2 niveau sur 255 sans le mode
      brouillon, 1,4 avec. Leçon : à demi-échelle le mode brouillon de `CIRAWFilter` ne gagne
      rien et s'éloigne plus du rendu plein ; il n'est plus utilisé.
      Mise en œuvre : `SourceImage.proxy` remplace le brouillon étiré (moitié de la photo,
      pour un RAW décodée à cette échelle par le moteur, pour les autres réduite ; rien sous
      2048 px de grand côté) ; `RenderPipeline.apply(…, scale:)` multiplie par l'échelle les
      quatre tailles en pixels (hautes lumières et ombres, netteté, adoucissement, grain) et
      réduit les remplissages de retouche ; `MaskRenderer` ajuste un masque de modèle fait à
      une autre taille, et ces masques sont calculés sur la copie réduite ; `CanvasRenderer`
      connaît `imageScale` (le zoom réel reste celui de la photo) et prévient quand zoom ou
      taille de vue changent ; `EditorModel.proxyServes` choisit : copie réduite tant qu'on
      n'est pas arrêté sur la photo, puis tant que l'écran ne demande pas plus de pixels
      qu'elle n'en a (10 % de marge une fois dessus, pour ne pas osciller) et que la recette
      n'a ni retouche ni débruitage. Mesuré par le vrai chemin de code sur les mêmes RAF,
      texture de 2800 px : 1,4 Go au plus haut au lieu de 4,5 ; curseur 6 ms au lieu de 13,
      curseur sous masque 4 ms au lieu de 6 ; voisine affichée en 9 ms ; le passage à la
      pleine taille (zoom) coûte 614 ms et remonte à 3,8 Go, rendus 3 s plus tard. Test de
      fidélité : rendu de la copie réduite contre rendu plein réduit, moins de 3 niveaux
      d'écart (`RenderPipelineScaleTests`). Non vérifié dans l'app par moi : à confirmer par
      Michaël au journal (« Preview of … on the proxy / the full resolution »).
      Restent : retouches et débruitage sur la copie réduite (les remplissages suivent déjà
      l'échelle ; le débruitage RAW demanderait un second décodage réduit) ; netteté et grain
      ne sont qu'approchés sous 100 % ; sur un écran plus large que la copie réduite (5K en
      plein écran pour 26 Mpx), l'éditeur reste en pleine taille comme avant.
      Retour de Michaël le 26/11/2026 : « ça m'a l'air de bien fonctionner. Le zoom est quand
      même assez lent sur un RAW », et une bordure claire autour de l'image en vue ajustée dès
      que Texture est réglée, qui disparaît en zoomant.
      Bordure : pas due à la copie réduite, révélée par elle. Texture travaille sur une copie
      deux fois plus petite pour les images de 2800 à 5500 px de grand côté, ce que sont
      devenues les copies réduites des 26 Mpx (les HEIC de 12 Mpx l'avaient donc déjà). Cette
      réduction n'était pas tenue à ses bords : Core Image la fusionne avec la mise à l'échelle
      du canevas, et le résultat lit hors de l'image. Bande de 14 à 20 % plus claire sur
      quelques pixels, seulement sur une image qui a du grain et pour un facteur d'affichage
      qui ne tombe pas rond (3120 px dans 1720 oui, dans 1716 non), d'où sa reproduction
      tardive : ni une image unie, ni un rendu à 100 %, ni le moteur logiciel ne la montrent.
      Corrigé par `clampedToExtent()` avant la réduction (`LocalContrast.reduced`), test sur
      une image de bruit dessinée par le canevas. Le voile réduit de la même façon mais floute
      ensuite très large : non vérifié.
      Zoom : chaque cran rendait tout le pipeline sur les pixels de la photo, et le premier les
      décodait (614 ms). Désormais, tant que le zoom ou la taille de la vue bougent, le canevas
      garde la copie réduite, agrandie au besoin, et la pleine taille n'arrive que 250 ms après
      l'arrêt ; à partir de 100 %, on reste sur les pixels de la photo (il n'y en a pas plus à
      l'écran que l'écran n'en a, et la copie agrandie serait floue). Pour que le retour à la
      copie soit immédiat, ses pixels sont décodés dans un tampon du modèle une fois arrêté sur
      la photo (`holdProxyPixels`, 52 Mo), comme la session le fait pour les voisines. La marge
      de 10 % ne sert plus d'hystérésis : la décision se prend toujours à l'arrêt. Non mesuré
      dans l'app. Confirmé par Michaël le 26/11/2026 : « le zoom est beaucoup plus réactif et
      le problème de bordure a disparu ».
      Inspecteur des ajustements resserré (11/11/2026, demande de Michaël : « pas très
      belle », trop haute). Chaque curseur passe de 56 à 36 pt : libellé et valeur sur une
      ligne, piste fine dessous, pleine largeur (dans un `Form` groupé, le `Slider` système
      n'occupait que la moitié droite : colonne de libellé vide, levée par `.labelsHidden()`),
      et les curseurs d'un groupe empilés dans une seule rangée du `Form` (`SliderStack`), sans
      séparateur ni marge entre eux ; titre du groupe dans la carte (`SectionTitle`), comme
      Vignette et Black & White. Colonne entière : environ 2 330 pt contre plus de 2 700.
      Le `Slider` système en taille mini a été écarté après essai par Michaël : remplissage
      bleu depuis la gauche sur chaque ligne (« trop de traits bleus »), double-clic de remise
      à zéro inopérant (il ne l'était déjà pas avant : le `Slider` garde le double-clic pour
      lui), pas de dégradé possible. Curseur dessiné à la main (`SliderTrack`) : piste grise
      ou en dégradé (`SliderGradients` : température, teinte, vibrance, saturation, les trois
      composantes du mélangeur de couleurs, les trois canaux du noir et blanc), petit pouce,
      valeur en couleur de texte principale quand elle a été modifiée. Souris gérée par une
      `NSView` (`SliderMouseView`) : à côté d'un glissement qui démarre au contact, le double
      tap de SwiftUI ne se déclenche pas, alors qu'une vue reçoit le nombre de clics. Appui
      sur le pouce : il part d'où il est ; appui ailleurs sur la piste : il vient sous le
      pointeur ; double-clic sur la piste ou sur le libellé : valeur par défaut. Vérifié hors
      écran par des événements souris adressés à la vue (une sonde lancée en arrière-plan
      n'est pas l'application active : `NSWindow.sendEvent` y avale les appuis simples).
      Interrupteur par groupe (11/11/2026, demandé par Michaël : éteindre un groupe sans
      perdre ses valeurs). Recette : `AdjustmentSet` liste les groupes éteints
      (`AdjustmentGroup` : balance des blancs, lumière, courbes, couleur, mélangeur, détail,
      effets), dans l'ordre de l'énumération, clé absente du document quand tout est allumé ;
      le moteur applique `AdjustmentSet.effective`, la copie sans les valeurs des groupes
      éteints, et `isIdentity` en tient compte. Noir et blanc reçoit son propre `isEnabled`,
      comme la vignette (éteints par défaut, ils portent leur interrupteur avec leurs
      réglages) : l'éteindre ne perd plus le mélange ; un document écrit avant se lit comme
      allumé. Inspecteur : `SectionSwitch` sur chaque carte, contrôles grisés mais visibles
      quand le groupe est éteint, piste sans dégradé. Annulable (un pas par bascule), par
      calque de masque comme les autres réglages. Limite assumée, la même que pour la
      vignette : une photo dont tous les réglages sont éteints est une photo non modifiée ;
      l'enregistrer retire la recette, donc les valeurs éteintes ne survivent pas à la
      fermeture dans ce seul cas.
      Mélangeur de couleurs repensé (12/11/2026, à partir d'une capture de Photomator que
      Michaël aimait : choix de la couleur et petit histogramme). Huit pastilles, une par plage,
      et les trois curseurs Hue / Saturation / Luminance de la plage choisie, au lieu de huit
      curseurs et d'un sélecteur de composante : la carte passe de 11 à 5 rangées. « Luminance »
      plutôt que « Brightness » : c'est le terme du modèle (`HSLValue.luminance`) et l'usage des
      mélangeurs HSL. Un point signale une plage déjà réglée, puisqu'une seule plage montre ses
      curseurs. Histogramme des teintes (`HueHistogram`, 360 cases d'un degré, les gris ne
      comptent pas) calculé sur l'image telle que
      le mélangeur la reçoit (`RenderPipeline.colorMixerUpstream` : la recette sans le
      mélangeur ni ce qui le suit, noir et blanc, grain, vignette, calques suivants) : il reste
      lisible en noir et blanc et ne bouge pas quand on règle le mélangeur, donc il n'est pas
      recalculé (clé : recette amont, masques et retouches disponibles). Échantillon de 160 px,
      comptage en Swift pur : 1,9 ms en Debug pour 25 600 pixels. Affichage : chaque plage a la
      même largeur (`HSL.hue(atStripPosition:)`), ses teintes sont donc au-dessus de sa
      pastille ; barres en moyenne par degré (les plages n'ont pas la même étendue). Première
      version : hauteur en racine carrée et barres de la plage choisie plus lumineuses, revues
      ci-dessous.
      Retour de Michaël le 12/11/2026, sur la même photo que dans Photomator : histogramme
      « peu lisible », à agrandir et à rendre plus éclatant ; le point sous la pastille décalait
      la pastille choisie vers le haut dans sa case ; reprendre l'idée d'un conteneur pour les
      pastilles. Corrigé : histogramme de 68 pt, 96 barres fines aux couleurs franches, toutes
      à pleine opacité (l'atténuation des plages non choisies ternissait tout quand la plage
      choisie était absente de la photo : retirée, avec `HSL.weight(of:atHue:)`), ligne de base
      de toutes les teintes ; échelle fixée par la huitième barre (sur 96) avec compression de
      ce qui dépasse, à la place de la racine carrée (essai abandonné, voir le second retour).
      Pastilles dans une bande façon contrôle segmenté, case choisie en relief ; marqueur de
      modification devenu un point blanc au centre de la pastille, sans effet sur la mise en
      page.
      Second retour le même jour, sur `DSCF2760.jpeg` : les barres « vont trop haut », l'affichage
      « sature facilement ». Mesuré sur cette photo : la bosse des orangés ne pèse que 2 à 8 % du
      pic bleu selon la pondération ; l'échelle au percentile la poussait à 95 % avec trois
      barres au plafond. Remplacée par une racine cubique de la part de la plus haute barre :
      seule celle-ci atteint le haut, rien ne plafonne, la bosse est à 42 % de la hauteur.
      Pondération revue en même temps : un pixel compte en entier dès que sa chroma atteint
      32/255, en proportion en dessous ; une zone vive ne pèse plus davantage qu'une zone
      simplement colorée, l'histogramme dit quelle surface chaque teinte couvre.
      Restent à décider : groupes repliables, valeurs en entiers.

#### Se passer d'Apple Photos, et premier lancement (30/12/2026)

- Demande de Michaël : « ajouter une option dans le logiciel pour désactiver complètement Apple Photos
  pour les personnes qui ne géreraient que des dossiers locaux ». Écran d'accueil proposé en
  réponse, validé (« très bonne idée pour le premier lancement »).
- [x] Réglage « Use the Apple Photos library » (`LibraryCatalog.usesPhotos`) : une vraie désactivation, pas
      une section masquée. Listes, albums, index et observateurs sont relâchés ; Map, Dates,
      Keywords et l'import ne connaissent plus que les dossiers. L'index et la corbeille restent.
- [x] Écran d'accueil (`WelcomeView`) : avant, l'appli s'ouvrait sur Photos et demandait l'accès
      d'emblée. Il ne s'affiche pas pour qui utilisait déjà l'appli (`PhotosUse.resolve`).
- Limite connue : un mot-clé déplacé dans la hiérarchie pendant que Photos est désactivé ne réécrit
  pas les photos de la photothèque ; elles gardent leurs anciens parents une fois réactivée.
- [x] Vérifié par Michaël dans l'appli : « le réglage fonctionne ».

### Phase 3 — Au-delà du MVP (selon l'envie)

- [ ] Fonctions « intelligentes » via Vision/Core Image : auto‑amélioration, redressement
      automatique de l'horizon, masque de sujet / arrière‑plan, ajustements par zone
      (pinceau, dégradé, masque ML).
      Masques, étape 1 faite le 30/10/2026 (`docs/masques.md`) : modèle en composants,
      dégradés linéaire et radial, plages de luminance et de couleur, fusion par masque,
      géométrie en deux temps, calques dans l'inspecteur avec menu Add/Subtract/Rename/
      Duplicate/Invert/Delete, curseurs par calque, superposition rouge. Étapes 2 à 4 le même jour :
      sujet, arrière-plan, personnes (Vision), ciel et seize classes de scène (DETR embarqué,
      affinage Vision), pinceau et poignées des dégradés sur le canevas (une poignée, une
      fonction : largeur, hauteur et rotation séparées). Reste : pipette de luminance et de
      couleur, choix d'une instance de sujet au clic, masques en vignette dans la liste des
      calques. Retour de Michaël le 30/10/2026 : le pinceau est « un peu lent au dessin, mais
      acceptable » et l'UI/UX des masques sera revue plus tard, sans priorité.
      Pinceau accéléré le 30/10/2026 : mesuré sur 5 traits de 150 points plus un trait en
      cours, chaque point repeignait tout le masque en CPU, 23 ms à rayon 0,03 et 177 ms à
      rayon 0,1 (Debug). Le bitmap du dernier pinceau reste ouvert et seuls les nouveaux
      « dabs » y sont tracés (une tache pré-rendue par trait, tamponnée au pixel près) : 0,14 ms
      et 0,5 ms par point. Le repaint complet (ouverture, annulation) reste à 18 et 166 ms.
      Mais dans l'app (1/11/2026) les points n'arrivaient toujours que toutes les 31 ms, pour
      1 ms de modèle et 6 ms de canevas : le reste était SwiftUI, qui réévaluait l'inspecteur à
      chaque mutation de la recette. Le trait en cours reste désormais hors de la recette
      (`previewRecipe` le fusionne pour l'aperçu) et n'y entre qu'au relâchement : 8,5 ms par
      point, soit la cadence de la souris, une image par point. Leçon : pendant un geste, ne pas
      écrire dans une propriété observée par beaucoup de vues ; le journal « Brush stroke »
      (notice) donne la répartition modèle / encodage / GPU par trait.
      Interface des masques revue le 16/12/2026. Demande de Michaël : « On va revoir l'interface
      des masques, qui est très peu claire actuellement », bloc à placer « au-dessus des presets
      (car on applique un preset à un masque sélectionné) », puis « soit faire un peu comme un
      système de layers hiérarchique, soit faire comme Photomator. Le but est d'avoir quelque
      chose de facilement compréhensible. À l'heure actuelle, une fois un masque sélectionné, on
      ne comprend pas du tout comment ajouter un autre masque […] et il y a trop d'informations
      affichées sans vision globale des masques. Par ailleurs, le fait de pouvoir ajouter /
      soustraire des sous-masques est trop visible ». Retenu : la liste hiérarchique dans
      l'inspecteur (toujours visible, plutôt qu'un popover), en deux cartes.
      - Carte « Masks », sous l'histogramme et au-dessus des presets : Whole Photo, puis une
        ligne par masque (icône du type, nom, interrupteur), ses composants en lignes
        indentées dessous seulement quand il en a plusieurs (pastille « moins » ou « croix »
        sur l'icône de ce qui soustrait ou intersecte). La ligne sélectionnée est remplie en
        gris et porte seule le bouton « … ».
      - Deux retouches le même jour, après essai dans l'appli. L'interrupteur de chaque ligne
        devient une case à cocher (question de Michaël : « un mini-switch ou une checkbox (avec
        le même fond dégradé) en bout de ligne pour que ça fasse moins chargé ? », puis « ok
        pour du carré arrondi. Je serai pour une case maison ») : `SunriseCheckboxStyle`,
        deuxième contrôle dessiné par nous, sur un vrai `Toggle`. Et « Add Mask », d'abord en
        dernière ligne de la liste, devient un bouton « + » rond au bout du titre « Masks »
        (proposé par Michaël) : il ne bouge ni avec la longueur de la liste ni avec la
        sélection, et la carte perd une ligne.
      - Case à cocher sur les sous-masques aussi (Michaël : « Ajouter je pense la case à cocher
        pour les sous masques aussi ») : `MaskComponent.isEnabled`, absent des recettes déjà
        écrites et lu comme vrai ; un composant éteint garde ses réglages, `MaskRenderer`
        l'ignore, le canevas n'en montre plus les poignées, et un masque dont tout est éteint
        ne sélectionne rien (`Mask.isEmpty`).
      - Carte du masque réduite à ce que le canevas ne règle pas. Michaël : « Est-ce que
        l'encadré des paramètres du masque ne serait pas à supprimer ? Au final on édite de
        manière visuelle (exemple le feather du linear gradient) ». Arbitrages validés un à
        un : Show Mask devient un bouton œil dans le titre, à côté du « + » (« Ça sera
        beaucoup plus clair qu'actuellement ») ; Invert passe dans le menu du masque ; Feather
        n'est plus proposé pour un masque fait de dégradés seuls (sauf s'il en a déjà) ;
        Density est gardé et s'appelle « Opacity » à l'écran (« Density » est le terme de
        Photoshop, peu parlant ailleurs ; le champ `Mask.density` garde son nom) ; plages de
        luminance et de couleur et pinceau restent, le pinceau avec un sélecteur
        peindre / gommer à deux icônes ; le fondu du dégradé radial devient une poignée
        (losange sur l'axe de la largeur, à l'opposé de la poignée de largeur, avec l'ellipse
        intérieure en pointillé), jamais à moins de 26 points du centre pour ne pas se poser
        sur sa poignée. La carte n'a plus de titre : une ligne « Opacity » pour un dégradé.
        Gestes du canevas non testables hors écran : à vérifier dans l'appli.
      - Renommage dans la ligne (Michaël : « Le rename pourrait-il être inline plutôt que dans
        une modale ? ») : le nom devient un champ système dans la liste, par le menu ou au
        double-clic ; Entrée ou un clic ailleurs garde le nom, Échap abandonne, un nom vide
        rend au masque son nom par défaut. Focus et touches à vérifier dans l'appli.
      - Teinte rouge du masque refaite (`MaskTint`, RenderEngine). Michaël : « Lorsqu'il y a
        beaucoup de blanc sur la photo, la partie "feather" des gradients semble ne pas
        apparaître ». Deux causes. Le mélange se faisait en lumière linéaire, où 30 % de masque
        sur du blanc donne un rouge que l'œil ne distingue pas du blanc (et rien du tout sur
        des hautes lumières au-delà du blanc) : la photo est ramenée à 0…1, encodée sRGB,
        teintée, puis décodée. Et le rouge translucide était passé tel quel à
        `CIBlendWithMask`, qui remplace au lieu de superposer : sous un masque plein la photo
        disparaissait derrière un rouge assombri par le fond du canevas ; la teinte est
        maintenant posée sur la photo avant le mélange. Leçon : une surimpression qui doit se
        lire se mélange en valeurs d'affichage. Poignées et tracés blancs bordés d'une ombre
        sombre, invisibles sinon sur un ciel blanc. Test sur du blanc à 1 et à 3.
      - Vignettes des masques (Michaël : « Mettre des vignettes du masque à la place des icônes
        si possible et selon ce que tu en penses »). Retenu : vignette pour chaque masque
        (blanc sur noir, cadre recadré), icône du type gardée pour les sous-masques, dont le
        type est ce qu'on cherche à lire, et pour Whole Photo. `MaskThumbnail` (RenderEngine)
        dessine le masque sur une copie de la photo réduite à 192 px, pas sur la photo puis
        réduit ; `EditorModel.maskThumbnails` les refait hors du fil principal 80 ms après le
        dernier changement de ce dont elles dépendent (masques, géométrie, masques de modèle
        arrivés), donc jamais pour un curseur d'ajustement. Le poids du masque est le gris
        affiché (lu en lumière linéaire, un fondu paraissait blanc presque partout). Reste
        de la liste d'origine : glisser pour réordonner.
      - Aperçu au survol (idée de Michaël : « avoir un aperçu du masque au passage de la souris
        sur le masque ») : `EditorModel.maskPreview`, non observé, teinte sur le canevas le
        masque de la ligne survolée sans le sélectionner, que Show Mask soit actif ou non ; sur
        un sous-masque, ce qu'il sélectionne seul. Les poignées restent celles du masque
        sélectionné. Survol non testable hors écran : à vérifier dans l'appli.
      - Carte du masque sélectionné, à part : son nom, Show Mask, les réglages du composant
        choisi dans la liste, puis Feather, Density, Invert. Les curseurs de position des
        dégradés (Start, End, Center X/Y, Width, Height) sont retirés : les poignées du canevas
        les remplacent, et un masque ajouté s'affiche d'emblée (`showsMaskOverlay`) pour
        qu'elles soient là.
      - Ajouter, soustraire, intersecter : dans le menu « … » (ou clic droit) du masque
        uniquement ; l'opération d'un composant se change dans le menu de sa ligne. Le
        sélecteur Add/Subtract/Intersect par composant a disparu des cartes.
      - Le bandeau « Editing » ne s'affiche plus que pour un masque (« Editing Mask: Sky »).
      - Pour que la place de la carte dise vrai, presets et copier-coller de l'éditeur
        agissent sur le calque en cours d'édition (ils écrivaient toujours le calque global) ;
        le collage depuis la grille reste sur la photo entière.
      - Vérifié hors écran par `editor-display` du banc des vues (trois états ajoutés :
        composant ajouté, deuxième masque, masque éteint) ; `piece-masks` au niveau de
        `piece-none` par cran de curseur. Les clics (sélection, menus) restent à vérifier dans
        l'appli. Reste : glisser pour réordonner (les vignettes sont faites, plus haut).
- [ ] Super‑résolution et débruitage via modèles open source convertis en Core ML.
      Débruitage, état des lieux du 19/11/2026 (l'étape 1, sans modèle, est dans la phase 2) :
      - macOS 27 apporte un décodeur RAW « version 9 » (`CIRAWDecoderVersion.version9`, API
        publique) qui dématrice et débruite par un modèle Core ML en tuiles ; à choisir par
        fichier (`supportedDecoderVersions`), ressources téléchargées à la demande
        (`downloadResources`). Sur cette machine (27.2) : 69 boîtiers listés
        (`supportedCameraModels(with:)`), chez Fujifilm seulement X-T5 et X-T50 ; un RAF de X-T4
        et un de X100V l'acceptent quand même, un RAF de X-T30 (le boîtier de Michaël) non.
        Essai sur le RAF de X-T4 : rendu nettement plus propre que la version 8 (plus de
        « vermicelles » X-Trans), premier décodage 1,4 s au lieu de 0,6 à 0,7 s, curseur de
        luminance 10 à 14 ms, pas de réglage du bruit de couleur. Piste : un choix « Enhanced »
        là où le fichier l'accepte ; `RAWDecoder` est le bon endroit.
      - Modèles tiers déjà en Core ML sous licence permissive (recherche du 19/11/2026, non
        téléchargés) : seul SCUNet (`scunet_color_real_psnr`, Apache 2.0, conversion
        communautaire `markhamilton/scunet-coreml` sur Hugging Face, 67 Mo, tuiles de 512 px,
        sans réglage de force) passe le filtre de la licence ; à reconvertir depuis les poids
        d'origine ou à valider contre PyTorch. NAFNet (MIT, entraîné sur SIDD) n'existe pas en
        Core ML pour le débruitage : à convertir soi-même. Écartés pour licence non commerciale :
        Nagi Denoise (poids CC BY-NC), MPRNet et MIRNetv2. Un tel modèle se calcule une fois, hors
        du fil principal, puis se mélange à l'original (comme les retouches), et servirait
        surtout aux JPEG/HEIC et aux boîtiers sans version 9.
- [x] Outil de retouche/suppression d'objets (approche simple d'abord : clonage,
      inpainting basique). Faisabilité sans modèle vérifiée le 9/11/2026, voir « Étude de
      faisabilité : pinceau correcteur » plus haut, essai sur de vraies photos compris.
      Intégré à l'appli le 10/11/2026 :
      - **Recette** : `EditRecipe.retouches`, une `Retouch` par trait (points, rayon, numéro
        d'algorithme pour qu'un futur remplissage ne change pas les photos déjà retouchées).
        Points en coordonnées unitaires de l'original, avant toute géométrie : la retouche
        reste sur l'objet quand on recadre, tourne ou redresse (`Geometry.sourcePoint` /
        `referencePoint`, vérifiés contre `GeometryRenderer`). La clé est absente du JSON des
        photos sans retouche : version de recette inchangée, les sidecars existants restent
        lisibles.
      - **Moteur** : `PatchFill` (porté du prototype) dans une cible à part du paquet
        RenderEngine, `HealingFill`, toujours compilée avec `-O`. Mesuré : 38 s en Debug sans
        optimisation contre 59 ms avec, pour un trou de 147 px dans 700 × 700 ; l'appli étant
        testée en Debug, c'était inutilisable autrement. Leçon : des boucles serrées sur des
        pixels en Swift pur ne supportent pas `-Onone` ; les isoler dans une cible optimisée
        plutôt que d'optimiser tout le paquet.
      - **Rendu** : `RetouchRenderer` rastérise le trait (élargi de 15 %, au moins 2 px, leçon
        des vraies photos), lit les pixels alentour en flottants sRGB étendu (les hautes
        lumières d'un RAW survivent), remplit, et rend une image de la taille de la zone,
        transparente ailleurs. Le pipeline ne fait que la composer sur l'original avant la
        géométrie : rien n'est recalculé par mouvement de curseur. Au-delà de 6 Mpx de zone de
        travail, le remplissage se fait sur une copie réduite.
      - **Éditeur** : le trait en cours reste hors de la recette (leçon du pinceau des
        masques) et se dessine en SwiftUI par-dessus le canevas ; au relâchement il entre dans
        la recette (une étape d'annulation nommée « Retouch ») et son remplissage se calcule
        en tâche de fond avec le contexte du canevas (un RAW n'est pas redécodé). Chaque
        remplissage dépend des précédents : ils sont jetés à partir du point où la liste
        diverge, et gardés pour le « rétablir » quand elle est seulement raccourcie.
      - **Interface** : onglet « Retouch » de l'inspecteur (pansement, touche R), outil au même
        titre que le recadrage ; taille du pinceau (curseur, touches [ et ]), nombre de
        retouches, « Remove All ». Pincer pour zoomer, Option-glisser pour se déplacer. Au
        passage, le calque des masques suit lui aussi le zoom et le déplacement du canevas
        (`CanvasRenderer.imageRect`), ce qu'il ignorait.
      - **Vérifié sur deux vraies photos par le chemin de l'appli** (`EditRenderer.jpeg`, test
        temporaire non versionné) : bateau bleu effacé puis redressement, miroir et exposition
        appliqués par-dessus, au bon endroit ; poteau effacé d'un seul trait. 58 à 174 ms par
        retouche en 1280 px, dont la moitié à lire les pixels. Deux défauts que les scènes de
        synthèse ne montraient pas, corrigés avec tests : (1) un trait fin dans une zone
        étroite (le poteau) n'était pas rempli, la pyramide descendait jusqu'à une échelle où
        le trou, épaissi, ne laissait plus aucun patch source ; elle s'arrête désormais à la
        dernière échelle qui a plus de matière que de trou ; (2) l'épaisseur du trait était
        mesurée dans son propre cadre, qu'il remplit bord à bord, donc surestimée, et la zone
        de recherche trois fois trop large. Leçon : essayer le chemin réel sur de vraies
        photos avant de conclure, les tests de synthèse étaient verts.
      - **Retour de Michaël (10/11/2026)** après quelques essais dans l'appli : intégration
        validée, mais le résultat de l'outil « n'est pas génial » ; à reprendre plus tard, sans
        priorité. Cas précis à recueillir à ce moment-là. Pistes déjà identifiées : raccord au
        bord, recherche de patchs à plusieurs échelles (perspective), modèle (LaMa) pour les
        structures uniques.
      - **Reste** : essai à la main dans l'appli (peinture, zoom, annulation), non fait ici ;
        raccord au bord (léger contour sur les fonds en dégradé) ; masques de sujet calculés
        sur l'image non retouchée ; à l'ouverture d'une photo retouchée, l'objet réapparaît
        le temps du calcul ; pas de liste pour supprimer une retouche précise.
- [ ] Historique des modifications d'une photo (demande de Michaël, 18/11/2026) : la liste des
      modifications faites, datées, avec la possibilité de revenir à une version donnée.
      Point de départ : depuis le 18/11/2026, chaque étape d'annulation de l'éditeur porte un
      nom précis (« Exposure », « Rotate Right », « Add Sky Mask »…), déduit de la différence
      entre la recette avant et après (`EditActionName`, EditorKit) ou donné par l'opération
      (« Apply Preset », « Paste Adjustments »). Aujourd'hui ce nom est une chaîne anglaise, en
      mémoire seulement (`EditorModel.undoNames`), et l'historique d'annulation se perd à la
      fermeture de la photo. À prévoir le moment venu :
      - faire de `EditActionName` une valeur structurée et `Codable` (réglage, action, calque),
        traduite en texte à l'affichage : un historique enregistré doit survivre à un
        changement de langue de l'appli ;
      - une entrée par étape : nom, date, et la recette d'après (ou un écart), pour revenir à
        n'importe quelle version ;
      - où l'enregistrer : le sidecar pour les dossiers ; pour Photos, `PHAdjustmentData` a une
        taille limitée, donc probablement le catalogue, avec la recette courante qui reste la
        vérité ;
      - les gestes regroupés tels qu'aujourd'hui (une entrée par geste, pas par mouvement de
        curseur), et peut-être fusionner les retouches successives d'un même réglage.
      - **Cadrage du 30/11 et du 17/12/2026.** Demande de Michaël : « Dans un panel, on pourrait
        voir toutes les modifs faites sur la photo ("Exposure changed", "Temperature changed")
        avec date et heure. Et on pourrait créer des snapshots (nommés). En passant la souris sur
        chaque snapshot, on verrait la prévisualisation de la photo à cette étape et on pourrait
        y revenir. Voire créer une photo dupliquée à partir de cette version. » Ses arbitrages :
        journal local à la machine (« Stockage local : ok »), panneau en onglet de l'inspecteur
        (« tentons l'onglet »). Proposé et non contredit : le journal (automatique, élagable) et
        les snapshots (nommés, jamais élagués) sont deux objets ; rien dans la recette, que
        « Reset » supprime ; des recettes entières par étape plutôt que des écarts (à mesurer
        avec beaucoup de traits de pinceau) ; revenir à une étape ajoute une étape au lieu de
        tronquer la suite ; l'historique ne couvre que la recette (ni note, ni drapeau, ni
        mots-clés). Snapshots : dans le sidecar pour les dossiers, pour qu'ils suivent la photo
        (« Oui ok pour le sidecar pour les dossiers », 17/12/2026) ; en local pour Photos.
        Question de Michaël le même jour : mettre aussi tout le journal dans le sidecar
        serait-il trop lourd ? Non mesuré ; à mesurer à l'étape 2 (taille d'une recette simple
        et d'une recette chargée en traits de pinceau, fois quelques centaines d'étapes) avant
        de fermer la porte. Ce qui pèse contre, au-delà des octets : le sidecar est réécrit en
        entier à chaque enregistrement et relu par les scans.
      - [x] **Étape 1, le 17/12/2026 : l'onglet History sur la session en cours.**
        `EditHistoryEntry` (nom, date, recette d'après) ; `EditorModel.history` remplace
        `undoNames` et suit la pile d'annulation (⌘Z retire la dernière entrée, le rétablissement
        la remet avec sa date) ; `openingEntry` est la photo telle qu'ouverte, dernière ligne de
        la liste. `revert(toHistoryEntry:)` pose la recette de l'étape comme une nouvelle étape
        « Revert to … », annulable. Survol : `previewHistoryEntry` fait rendre la recette de
        l'étape par le canevas à la place de la recette (comme la LUT essayée), après 120 ms sur
        la ligne ; aucune vignette stockée. Après un clic, la liste glisse une autre ligne sous
        un pointeur immobile : elle n'est pas prévisualisée tant que le pointeur n'a pas bougé
        (`onContinuousHover` en coordonnées de la fenêtre), sinon elle masquerait le résultat du
        clic. Limites connues : les masques calculés par modèle et les remplissages de retouche
        que la recette courante n'a plus ne sont pas recalculés pour l'aperçu (l'étape s'affiche
        sans eux) ; les noms restent des chaînes anglaises ; survol et clic non essayés à la
        main, seulement compilés et testés par le modèle (`EditorHistoryTests`).
      - [x] **Étape 2, le 17/12/2026 : le journal enregistré** (« ok pour l'étape 1, on passe à
        l'étape 2 », après essai de Michaël).
        - `EditHistoryStore` (acteur, EditorKit) : un fichier par photo, nommé d'après son
          identifiant, dans `Application Support/History`. Lu à l'ouverture sans la retenir
          (les étapes des sessions passées rejoignent la liste à leur arrivée), réécrit après
          chaque enregistrement réussi de la recette ; un enregistrement attend la lecture. Sans
          magasin (tests, aperçus) rien n'est gardé : l'appli passe `.shared` à `EditorSession`
          et à `BatchEditing`.
        - `EditHistoryLog.starting` : le journal gardé se termine toujours par la photo telle
          qu'on la trouve. Si la recette n'est pas celle de la dernière étape gardée (modifiée
          ailleurs, ou avant l'historique), une étape « Opened Photo » (« Original » sans
          retouche) repart de là. Piège trouvé par les tests : une photo sans retouche est lue
          avec un calque d'identifiant neuf à chaque fois, deux recettes vides ne sont donc pas
          égales ; elles sont comparées à part (`isUntouched`).
        - **Mesure, et format qui en découle.** Recettes simples, 200 étapes : 46 Ko de JSON,
          6 Ko compressés (LZFSE), 1,6 ms. 200 traits de pinceau de 150 points, chaque étape
          tenant la recette entière donc tous les traits d'avant : 136 Mo de JSON, 40 Mo
          compressés, 11,6 s (Debug). Inacceptable (Michaël : « effectivement je n'avais pas
          pensé aux brushes qui seraient lourds »). D'où `PathPool` (EditModel) : placé dans le
          `userInfo` de l'encodeur, il fait écrire à chaque trait de pinceau et à chaque retouche
          le numéro de son chemin au lieu de ses points, et le fichier écrit chaque chemin une
          fois. Même cas : 415 Ko en 130 ms. Sans réserve de chemins une recette s'écrit entière,
          le sidecar ne change pas. Les recettes restent entières par étape, sans écarts.
        - Valeurs : `EditActionName.amountChange` rend l'avant et l'après quand la seule
          différence entre deux recettes est un curseur à une valeur, sur un calque ; affiché
          comme les curseurs (« +0.35 → +0.80 »). Les autres réglages (vignette, mélangeur,
          courbes, géométrie) n'ont pas encore de valeurs.
        - Fusion : `EditHistoryLog.merged` réunit les étapes consécutives du même curseur dont
          les valeurs se suivent (même nom sur un autre calque : pas fusionné), en gardant la
          dernière. Appliquée à l'affichage et à l'écriture ; la pile d'annulation reste à un
          geste par étape. Élagage : les 200 dernières étapes après fusion.
        - Grille : coller des réglages, tourner ou retourner écrivent une étape par photo ;
          leur annulation la retire, leur rétablissement en écrit une nouvelle
          (`BatchEditing.RecordedSteps`).
        - Onglet : une section par jour (« Today », « Yesterday », puis la date).
        - Écarté pour l'instant : les noms structurés et `Codable` annoncés. Les noms restent
          les chaînes anglaises du menu Edit, écrites telles quelles dans le fichier ; à
          reprendre quand l'appli sera traduite (pas de rétrocompatibilité d'ici là).
        - Reste : le fichier d'une photo supprimée ou déplacée hors de la bibliothèque n'est
          pas nettoyé ; une copie ne reprend pas l'historique de son modèle ; aperçu au survol
          toujours sans les masques par modèle ni les remplissages que la recette n'a plus ;
          persistance et étapes de la grille essayées par les tests seulement, pas à la main.
      - [x] **Étape 3, le 22/12/2026 : les snapshots, et la copie à partir d'une version**
        (« On peut poursuivre avec la création des snapshots ? »).
        - `EditSnapshot` (nom, date à la seconde, recette entière) ; `SnapshotList` (EditorKit)
          tient ceux d'une photo, une seule liste vivante par photo et source : les annulations
          la gardent et passent par la source, donc annuler après avoir changé de photo, ou
          après l'avoir rouverte, fonctionne. Chaque écriture relit ce qui est gardé et y
          applique son changement. Des snapshots illisibles ne sont jamais écrasés : l'erreur
          s'affiche et le bouton + est désactivé.
        - Stockage opaque pour LibraryKit, comme la recette (`LibrarySource.snapshotData`,
          `saveSnapshotData`) : clé `snapshots` du sidecar pour un dossier, un fichier par photo
          dans `Application Support/Snapshots` pour Photos (`PhotosSnapshots`). Les chemins de
          pinceau y sont écrits une fois, quel que soit le nombre de snapshots
          (`PathPooledDocument`, partagé avec le journal). Le sidecar reste en version 2.
        - Copie à partir d'une version : `LibrarySource.duplicate(_:with:undoManager:)`. Dossier :
          la recette va dans le sidecar de la copie. Photos : la copie est créée depuis les seuls
          originaux et reçoit la retouche dans la même transaction
          (`PHContentEditingOutput(placeholderForCreatedAsset:)`). Une copie, celle-ci ou
          l'ordinaire, emporte les snapshots ; pas le journal.
        - Aperçu exact : les masques par modèle et les remplissages de retouche d'une version
          sont calculés en fond pour elle (`resolveVersionParts`), en reprenant ceux de la
          retouche en cours quand ils sont communs, et gardés pour les quatre dernières versions
          montrées. Lève la limite notée aux étapes 1 et 2, pour le journal aussi.
        - Reste : la création de la copie dans Photos n'est pas testable sans photothèque, à
          essayer à la main ; une copie faite depuis l'éditeur n'est signalée par rien d'autre
          que son arrivée dans la grille.
      - [ ] Lisibilité de la liste, deux remarques de l'agent sur la capture de l'onglet faite pour
        le site, notées à la demande de Michaël (25/12/2026) :
        - les gestes successifs sur un même dégradé ou un même recadrage font une ligne chacun
          (quatre « Radial Gradient », deux « Crop » à la suite), là où ceux d'un curseur n'en
          font qu'une ;
        - les réglages du mélangeur (« Green Saturation », « Yellow Saturation ») n'affichent pas
          leurs valeurs (limite déjà notée à l'étape 2).
        - Même origine : `EditHistoryEntry.merged` ne réunit que des étapes qui ont des valeurs
          (`values`), et dont les valeurs se suivent. Donner des valeurs au mélangeur le ferait
          donc fusionner aussi ; un dégradé ou un recadrage n'a pas une valeur unique et demande
          une autre règle (même calque, même élément).
      - [ ] Étape 4 : snapshots automatiques (export, avant un preset ou un collage), comparer
        avec un snapshot plutôt qu'avec l'original.
- [ ] Import de photos depuis une carte SD ou un appareil (demande de Michaël, 19/11/2026) :
      la carte apparaît dans la barre latérale, on voit ses vignettes, on choisit les photos, la
      destination (dossier ou album Photos) et les options, puis on importe. Rien n'est codé
      dans l'appli ; ce qui suit est le cadrage discuté ce jour-là et le résultat du prototype.
      - **Brique système** : ImageCaptureCore, présent aussi sur iPadOS. Lu dans les en-têtes du
        SDK : `ICDeviceBrowser` annonce cartes en stockage de masse et
        appareils USB ; `ICCameraFile` donne vignette (`requestThumbnailData`, taille maximale
        réglable), métadonnées et téléchargement vers un dossier (`requestDownload`, options
        `ICDownloadsDirectoryURL` et `ICDeleteAfterDownload`) ; `ICCameraDevice` supprime
        (`requestDeleteFiles`, résultat par fichier, erreurs typées), éjecte (`requestEject`)
        et dit si la carte est verrouillée (`isLocked`, aussi par fichier sur `ICCameraItem`).
      - **Faisabilité vérifiée le 19/11/2026** (`Experiments/card-import/`, sonde signée avec
        quatre jeux de droits, sur une carte de 16 Go en FAT32 : 1154 JPEG, 77 CR2, 2 RAF,
        23 MOV, environ 23 Mo/s en lecture) :
        - **Bac à sable** : seul ou avec les droits actuels de Qaama, la carte n'est même pas
          annoncée. Avec `com.apple.security.device.usb` en plus, tout passe (liste, vignettes,
          copie dans le conteneur, suppression), sans autre droit ni question bloquante.
        - **Liste** : premiers fichiers après 0,4 s, un par rappel, les 1256 après 20 à 25 s :
          à afficher au fur et à mesure. Types réduits à `public.image` et `public.movie`,
          `isRaw` juste. Les THM des vidéos ne sont pas listés. Un fichier nommé hors de la
          convention des appareils (`QAAMATST.JPG`) n'a pas été listé, renommé `QAMA0001.JPG`
          il l'a été (pas creusé).
        - **Pas de chemin** : `mountPoint` et `fileSystemPath` sont vides, bac à sable ou non,
          et le volume ne se lit pas directement depuis le bac à sable. Tout passe par
          l'appareil : pas de lecture par ImageIOKit sans télécharger.
        - **Vignettes, le point dur** : `requestThumbnailData` coûte 650 ms par photo, pareil
          à 160 px, à 400 px, ou pour 40 demandes envoyées d'un coup (servies une à une) : le
          temps de lire le fichier entier. Un écran de 40 vignettes : 25 s ; la carte : plus de
          13 minutes. En lisant seulement les 128 premiers ko (`requestReadData`) et en sortant
          la vignette EXIF avec ImageIO : 82 ms à froid, 8 ms ensuite, mais 160 × 120 px.
        - **Aperçu en grand** : la vignette se demande jusqu'à 4096 px, JPEG comme RAF
          (4096 × 2731), en 0,4 à 0,8 s la première fois, 50 à 250 ms ensuite.
        - **Copie** : un RAF de 28,6 Mo en 1,27 s, taille vérifiée. **Suppression** : 3 ms, le
          fichier quitte la carte sans passer par son dossier `.Trashes`, le délégué est prévenu.
        - **Pour comparaison**, ImageIO directement sur le volume, hors bac à sable (ce que
          donnerait la carte désignée par `fileImporter`) : 1154 JPEG listés en 0,36 s,
          vignette EXIF en 10 ms, vignette de 400 px décodée en 349 ms.
        - **Non essayé** : paires RAW + JPEG (aucune sur cette carte), vignette EXIF des RAW,
          carte ou fichier verrouillé, éjection, carte retirée pendant une copie, sort du THM
          d'une vidéo copiée ou supprimée, appareil branché en USB.
        - **Conséquences** : ajouter le droit USB à l'appli ; la grille affiche d'abord les
          vignettes EXIF (lecture partielle), puis affine les seules cellules visibles par
          `requestThumbnailData`, en file, annulable au défilement ; l'aperçu en grand est une
          grande vignette, sans téléchargement.
      - **Architecture** (revue le 19/11/2026 en lisant la grille) : la carte ne stocke rien
        (ni notes, ni recettes, ni catalogue), mais elle se présente quand même comme un
        `LibrarySource`, sans aucune capacité (`CameraLibrarySource`) : `AssetGridView` sert
        alors telle quelle, avec ses mois, sa sélection, ses flèches et son zoom. Ce qui parle
        à l'appareil est derrière un protocole (`CameraConnection`, `CameraBrowser`), pour
        tester sans carte ; ImageCaptureCore n'en est qu'une mise en œuvre
        (`ImageCaptureBrowser`). Vers un dossier, on copiera et le scan sur changement externe
        fera apparaître les photos. Vers Photos, la création d'une photo depuis un fichier et
        son rangement dans un album sont à écrire.
      - **Étape 1 faite le 19/11/2026 : voir la carte dans l'appli.**
        - Droit `com.apple.security.device.usb` ajouté ; section « Devices » en haut de la
          barre latérale tant qu'un appareil est branché (`CameraDevices`), symbole selon le
          type (carte, téléphone, appareil). L'iPhone de Michaël, branché, y apparaît aussi :
          ImageCaptureCore l'annonce comme les cartes.
        - Leçon du 20/12/2026 (téléphone Android, Pixel 5, en PTP) : l'appli plantait juste
          après la liste. ImageCaptureCore envoie `cameraDevice(_:didReceivePTPEvent:)` depuis
          une file d'opérations à lui, pas le fil principal, et le contrôle d'isolement du
          MainActor à l'entrée du délégué (`@preconcurrency`) arrêtait l'appli, la méthode
          fût-elle vide. Une carte n'envoie pas d'événement PTP, d'où un plantage resté caché.
          Les méthodes du délégué qui ne font rien sont `nonisolated` ; celles qui servent
          (liste, session) arrivent bien sur le fil principal, vérifié sur le Pixel.
        - `CameraLibraryView` : la grille, le nom et le nombre de photos en titre, un bandeau
          pendant la lecture. La carte n'est lue qu'une fois sélectionnée.
        - Liste : les fichiers annoncés un par un sont regroupés (une mise à jour de la grille
          toutes les 0,5 s), triés du plus récent au plus ancien, les paires RAW + JPEG d'un
          même dossier en une photo, les vidéos comptées et laissées de côté (décision à
          prendre). Mesuré sur la carte, vue affichée : premières photos à 0,9 s, les 1233
          à 22,5 s.
        - Vignettes en deux temps, `LibrarySource.quickThumbnail` (nouveau, nil par défaut)
          puis `thumbnail` : la vignette EXIF lue dans les 128 premiers ko, rognée à la forme
          de la photo (les appareils la livrent en 4:3 avec des bandes noires pour une photo
          en 3:2 : vu sur la première capture), puis la vignette nette. Les CR2 ont une
          vignette EXIF, les RAF non (ils attendent la nette).
        - `CameraRequestQueue` : une demande à la fois, les lectures courtes avant les
          lectures de fichier entier, et une demande dont la tâche est annulée (cellule sortie
          de l'écran) n'atteint jamais l'appareil.
        - Leçon : demander les vignettes nettes pendant que l'appareil liste ses fichiers
          ralentit la liste (1000 fichiers en 34 s au lieu de tous en 25 s) et lit pour rien,
          les rangées bougeant encore. Elles attendent donc la fin de la liste. Un écran de
          24 vignettes est net en moins de 30 s après.
        - Nouvelle capacité `LibraryCapability.editing`, que la carte n'a pas : le menu
          contextuel de la grille n'offre alors ni l'éditeur, ni copier/coller les réglages,
          ni l'export. Un double-clic ne fait encore rien.
        - **Retour de Michaël le même jour** : « ça marche pas mal », mais pendant le
          chargement une vignette passait d'une photo à une tout autre. Vérifié d'abord sur la
          carte que la vignette EXIF et la vignette nette montrent bien la même photo (73
          photos comparées en 8 × 8 niveaux de gris : écart moyen 2/255, maximum 9). Puis
          reproduit dans une sonde avec un faux appareil lent (photos anciennes rouges,
          nouvelles bleues). Trois causes, corrigées :
          1. **La grille, pour toutes les bibliothèques** : quand un mois s'insère au-dessus,
             ses rangées sont celles qu'un autre mois tenait l'instant d'avant, et le
             `LazyVGrid` garde à l'écran les anciennes cellules sans jamais installer les
             nouvelles (les rangées sont bien construites avec les nouvelles photos, mais ni
             `==` ni `body` de leurs cellules ne sont appelés ; pareil fenêtre à l'écran). La
             carte y tombait sans arrêt, ses mois arrivant au fil de la lecture. Les cellules
             sont désormais identifiées par leur rangée et leur section (`GridRowID`,
             LibraryKit) : une rangée qui change de mois est une nouvelle cellule. Mesuré
             avant et après sur 74 000 photos en 238 mois : sélection 10 à 24 ms, saut à un
             mois 73 à 93 ms, mêmes dates à l'arrivée, redimensionnement 35 à 46 ms : pas de
             différence.
          2. Une cellule gardait les pixels de la photo précédente de sa rangée jusqu'à
             l'arrivée de la nouvelle vignette : sans conséquence quand elle arrive en
             quelques millisecondes, une autre photo affichée pendant des secondes avec une
             carte. `AssetThumbnailView` les efface après 150 ms si rien n'est arrivé.
          3. L'attente de la fin de la liste, dans `thumbnail`, ignorait l'annulation : les
             demandes des cellules sorties de l'écran ou changées de photo restaient en
             attente jusqu'au bout. Elle rend la main dès l'annulation.
          Leçon : une sonde avec un faux appareil lent et des couleurs par lot dit en une
          seconde ce qu'une cellule affiche vraiment ; les captures sur la vraie carte ne le
          montraient pas.
        - **Cases grises au bon nombre (demande de Michaël, 19/11/2026)**, à la place des
          photos qui arrivent au fur et à mesure : pendant la lecture, la vue montre une
          grille de vignettes vides et une barre de progression, puis les photos prennent
          leur place d'un coup, triées (`CameraLibrarySource` ne liste plus rien avant la
          fin ; `listingProgress` dit combien en attendre). Les remplir avant la fin n'est pas
          possible : la place d'une photo dépend des dates de toutes les autres, et l'appareil
          les annonce sans ordre. Le nombre vient du pourcentage que l'appareil donne
          (`contentCatalogPercentCompleted`) : photos trouvées divisées par la part annoncée.
          Mesuré : son compte court devant les fichiers remis, donc 560, 950 puis 1129 dans la
          première seconde pour 1233 photos, 1188 à partir de la deuxième ; l'estimation
          n'est donc prise qu'à partir de 10 % et gardée tant qu'une suivante ne s'en écarte
          pas de plus de 5 %. Sur la carte : cases grises à 0,7 s, « About 1 188 photos »,
          photos en place à 21 s, toutes les vignettes rapides de l'écran 0,3 s après.
          Essayée et écartée : l'option `ICEnumerationChronologicalOrder`, qui ne livre pas
          les fichiers par date sur cette carte et ne change pas la durée (13 à 21 s avec ou
          sans, d'une fois sur l'autre). Du coup l'attente de fin de liste dans `thumbnail`
          (cause 3 ci-dessus) n'existe plus : aucune cellule ne demande rien avant la fin.
        - **Les cases grises se remplissent pendant la lecture (demande de Michaël, même
          jour)** : `CameraLibrarySource.foundPhotos` donne les photos trouvées dans l'ordre
          où l'appareil les annonce, et la grille de lecture (`CameraReadingGrid`, non
          sélectionnable) montre leur vignette EXIF sur les premières cases. Cet ordre n'est
          pas celui de la grille finale (dates mêlées, vu sur la capture à 8 s) : à la fin de
          la lecture, toutes les photos changent de place une fois, pour se ranger par date.
          Durée de lecture inchangée (21 s). Pour que chaque photo arrive directement à sa
          place, il faudrait connaître tous les fichiers d'emblée : possible seulement en
          lisant le volume directement (0,4 s pour 1154 fichiers), donc avec un accès à la
          carte accordé par l'utilisateur dans un dialogue. Non fait, à décider.
        - **Étape 2 faite le 19/11/2026 : aperçu en grand et import vers un dossier.**
          - Aperçu (`CameraPhotoViewer`) : double-clic ou barre d'espace, à la place de la
            grille comme l'éditeur ; l'image est demandée à la taille de la vue, par pas de
            1024 px, 4096 au plus (`previewPixels`), sur une voie de la file qui passe avant
            les vignettes de la grille ; les deux photos voisines sont lues d'avance. Mesuré
            sur la carte : vignette EXIF tout de suite, image nette en moins de 1,5 s, photo
            suivante déjà nette 0,15 s après la flèche. Flèches et Échap vérifiés par des
            touches envoyées à la sonde ; le retour à la grille remet sa place et sélectionne
            la photo vue (`GridPlaceKeeper`, comme l'éditeur), non vérifié à l'écran.
          - Import (`CameraLibrarySource.startImport`, `CameraImport`) : chaque fichier est
            copié par l'appareil dans un dossier temporaire de l'appli, comparé à la taille
            annoncée, puis déplacé à sa place : une carte retirée ne laisse pas de fichier
            partiel parmi les photos. Rangement par jour (`ImportLayout`). Un fichier de même
            nom et même taille déjà là est compté « déjà importé » ; même nom et autre taille :
            le nouveau prend le nom libre suivant. Annulation : le dossier de destination
            enregistre « Import Photos », qui met les fichiers à la corbeille
            (`FolderLibrarySource.registerImport`). Éjection en option, et par le menu
            contextuel de la barre latérale.
            Depuis le 30/12/2026 (demande de Michaël), une icône d'éjection en bout de ligne pour
            les cartes (`SidebarDeviceRow`), inactive pendant un import ; un échec est affiché.
          - Choix d'interface : pas de cases à cocher, la sélection de la grille dit quoi
            importer (« Import 12 Selected… » ou « Import All… »), comme dans Photos.
          - Mesuré sur la carte : 3 photos dont un RAF, 51 Mo, en 2,6 s (le débit de la
            carte) ; un second passage les trouve déjà là.
          - Pas vérifié : le parcours dans l'appli lancée (bouton, feuille, barre, undo,
            écriture dans un vrai dossier depuis le bac à sable, éjection réelle) ; la feuille
            et la barre ne sont vues que rendues hors écran.
          - Retour de Michaël (19/11/2026) : « ça marche impeccable », « un très bon début » ;
            il faudra l'import dans Apple Photos avec choix de l'album et une case de recherche
            du nom d'album, les nouvelles photos seulement, et le reste du MVP.
          - **Destination Apple Photos, faite le même jour** : `ImportDestination.library`
            reçoit, photo par photo, les fichiers copiés et vérifiés ;
            `PhotoKitAssetChanges.create` en fait une photo (un RAW venu avec son JPEG : le
            JPEG en ressource principale, le RAW en ressource alternative, convention des
            paires dans Photos, non vérifiée sur une vraie paire), ajoutée à l'album choisi
            dans la même modification. La feuille propose « Apple Photos » au-dessus des
            dossiers, et l'album se choisit par la recherche d'« Add to Album »
            (`AlbumSearchView`, réutilisée telle quelle). Annulation : supprime les photos
            créées, ce que Photos demande à l'utilisateur, sans rétablissement possible.
            Testé avec une fausse bibliothèque ; **rien n'a été écrit dans la photothèque de
            Michaël** : la création réelle dans Photos reste à essayer dans l'appli.
          - Bouton « New… » à côté de « Choose… » (demande de Michaël, même jour) : une
            feuille demande le nom du nouvel album et le dossier d'albums où le créer
            (`NewAlbumSheet`, `PhotosAlbumFolderChoice`), création annulable par l'éditeur
            d'albums. Albums multiples à l'import : non fait, avis donné à Michaël (un seul
            album à l'import, le classement dans d'autres se fait ensuite depuis « Dernier
            import » avec « Add to Album »), à décider.
          - Reste du MVP : « nouvelles photos seulement » (photos déjà importées grisées ;
            Photos ne refuse pas les doublons par lui-même, il faudra donc garder une trace
            des imports), aperçu de l'arborescence de destination, « Dernier import »,
            suppression sur la carte.
        - **Étape 3 faite le 19/11/2026 : le reste du MVP.**
          - Nouvelles photos seulement : `ImportHistory` (fichier JSON d'Application Support,
            donnée de l'utilisateur comme les préréglages de filtres, pas le catalogue : rien
            sur le disque ne dit qu'une photo vient d'une carte) retient la signature de
            chaque fichier importé (nom, taille, date de prise de vue). Les photos déjà
            importées portent `LibraryAsset.isImported` : grisées avec une coche, bouton
            « Import N New… », sous-titre « N new ». Annuler un import les rend nouvelles
            (même étape du menu Édition que la corbeille).
          - Dernier import : entrée « Last Import » en haut de la barre latérale, vue du
            dossier ou de Photos restreinte aux photos importées
            (`LibraryCatalog.library(forLastImport:)`). Leçon : la restriction
            `onlyAssetIDs` est celle d'un groupe ouvert depuis la carte, avec son bouton
            « Back to the Map » qui la lève ; l'import a donc la sienne,
            `LibraryQuery.fixedAssetIDs`, que rien dans l'interface ne lève.
          - Demande de Michaël après essai : plusieurs entrées, avec la date et l'heure,
            conservées au relancement. Fait : section « Imports » de la barre latérale, les
            dix derniers imports (`ImportHistory.imports`), chacun sous sa date ; les fichiers
            d'un import sorti de la liste restent connus comme importés. Le premier format du
            fichier (un seul import, quelques heures le 19/11) est encore lu.
          - Retours de Michaël (19/11/2026) : section renommée « Last Imports » ; un import
            peut recevoir un nom (clic droit › « Rename… », annulable, `ImportRecord.name`),
            et retrouve sa date si le nom est vidé ; case « Hide Already Imported » dans la
            barre d'outils de l'appareil (`CameraLibrarySource.hidesImported`, retenue).
            Question posée : faut-il confirmer l'annulation d'un import ? Avis donné : non,
            vers un dossier les fichiers vont à la corbeille et le rétablissement les en
            ressort ; vers Photos, c'est Photos qui demande. À décider par Michaël.
          - Noter et marquer pendant la revue sur la carte : remis à plus tard (Michaël,
            19/11/2026).
          - Suppression sur l'appareil après import (case de la feuille, jamais retenue) :
            seules les photos arrivées à destination sont supprimées
            (`deleteImported(by:)`), une fois l'import fini.
          - Seconde copie de sauvegarde (19/11/2026) : la feuille propose un dossier, retenu
            par un signet de sécurité ; chaque fichier y est copié en plus, toujours rangé
            par jour, depuis la copie déjà lue de l'appareil (pas de seconde lecture). Une
            photo déjà à destination mais absente de la seconde copie est relue pour elle
            seule. Une seconde copie qui échoue n'arrête pas l'import : elle est signalée, et
            son fichier n'est jamais supprimé de l'appareil (`importedFileIDs` ne retient que
            ce qui est aux deux endroits). Pas vérifié : le signet et l'écriture sur un
            autre disque depuis le bac à sable, à essayer dans l'appli.
          - Retours de Michaël sur ce lot (19/11/2026) : la case à cocher dans la barre
            d'outils se lisait comme une case dans un bouton. Remplacée par un bouton à
            bascule au symbole de filtre du système (`line.3.horizontal.decrease`), allumé
            quand il filtre, avec la même commande dans le menu View (« Hide Already
            Imported ») : une barre d'outils porte des boutons, et chacune de ses commandes
            existe aussi dans la barre des menus. Et « Organize » propose cinq rangements par
            date au lieu d'un (`ImportLayout` : année/jour, année/mois/jour, année/mois,
            année, jour), l'aperçu des dossiers suivant le choix.
          - Vidéos (20/11/2026) : décision prise par défaut, à confirmer par Michaël : une
            case « Import the N videos too » de la feuille, cochée par défaut et retenue,
            quand on importe les nouvelles photos (pas avec une sélection, les vidéos n'étant
            pas dans la grille). Elles sont copiées comme les photos (rangement, seconde
            copie, historique : jamais deux fois) ; vers Photos, créées comme vidéos
            (ressource `.video`, non vérifié dans une vraie photothèque). Qaama ne les montre
            pas, et leurs fichiers THM restent sur la carte. Puis, sur demande de Michaël le
            même jour (« une vignette de la vidéo (sélectionnable ou non) et un élément visuel
            clair ») : les vidéos sont listées dans la grille de l'appareil, à leur date, sous
            une pastille « Video » (`LibraryAsset.isVideo`), sélectionnables, importables et
            supprimables comme les photos. Pas vérifié : que l'appareil fournit une vignette
            pour une vidéo (carte retirée) ; Michaël essaiera avec une vidéo sur une carte.
          - Tri de ce qui restait (20/11/2026), validé par Michaël : on fait les mots-clés à
            l'import et l'ouverture de la carte à l'insertion ; on laisse le renommage par
            modèle, les préréglages d'import, les cases par journée, auteur et copyright, et
            le préréglage d'ajustements.
          - Mots-clés à l'import : Michaël a demandé « une interface plus sympa pour les
            saisir (facilité de sélectionner les existants + en créer des nouveaux, avoir des
            petits "tags" », à reprendre ensuite dans le panneau Info. Fait avec le champ à
            jetons du système (`NSTokenField`, `KeywordTokenField`), qui propose en tapant les
            mots-clés déjà utilisés (`LibraryCatalog.knownKeywords()` : dossiers et index
            Photos). Vers un dossier, les mots-clés vont dans un sidecar écrit à côté de
            chaque photo importée (sur le RAW d'une paire, pas sur les vidéos) ; vers Photos,
            dans la demande de création. Reste : reprendre ce champ dans le panneau Info et
            la barre de l'éditeur (`KeywordsField`, encore un champ texte à virgules). Souhait
            noté pour plus tard : une hiérarchie de mots-clés.
            Piste de Michaël le 02/12/2026, encore « à voir » : la hiérarchie dans le sidecar
            pour les dossiers ; pour Photos, « des métadonnées stockées dans le logiciel et on
            ajouterait sans hiérarchie l'ensemble des tags dans le stockage d'Apple Photos,
            pour garder la compatibilité entre logiciels ». Photos n'a que des mots-clés plats
            (Aperture aplati à la migration) ; Lightroom Classic écrit les chemins dans
            `lr:hierarchicalSubject` (`Animaux|Oiseaux|Mésange`) et la liste aplatie (feuille
            et parents) dans `dc:subject`. Retenu par Michaël le même jour (« je penche pour la
            2 aussi ») : ne garder dans Qaama que l'arbre du vocabulaire, pas les mots-clés de
            chaque photo, et déduire la hiérarchie des mots-clés plats que Photos tient (résiste
            aux retouches faites dans Photos, rien à réconcilier). À trancher le moment venu :
            un même nom sous deux parents (indistinct à plat, plutôt interdit), le renommage
            ou le déplacement d'un nœud (réécriture en lot par `write(_:)`, annulable).
            Séparateur réservé dès maintenant, à la demande de Michaël (« peut-être qu'il faut
            interdire le séparateur en effet ») : `|` comme Lightroom (`KeywordName`). Un
            mot-clé saisi dans Qaama le perd (champ à jetons à la création du jeton, champ à
            virgules à l'enregistrement) ; un mot-clé déjà présent, lu dans Photos ou un fichier,
            le garde, pour ne rien réécrire qu'on n'a pas demandé.
            Mise en œuvre lancée le même jour (« on commence à implémenter la hiérarchie ? », avec
            « une entrée "Keywords" dans le panel de gauche, sous "Map" et "Dates" »). Choix de
            Michaël : même principe pour les dossiers que pour Photos (arbre dans Qaama, mots-clés
            plats dans le sidecar) ; ranger un mot-clé sous un parent réécrit les photos qui l'ont
            (parents ajoutés, annulable) ; le panneau Info ne montre que les feuilles, « mais avec
            un petit icône + tooltip (ou déploiement de la hiérarchie au hover) pour voir la
            hiérarchie » ; commencer par le modèle et la barre latérale.
            - [x] Modèle : `KeywordTree` (mot-clé → parent, ancêtres, descendants, plan pour la
              barre latérale, refus des boucles), gardé par `KeywordTreeStore` dans
              `KeywordTree.json` d'Application Support (donnée utilisateur, pas le catalogue).
            - [x] Keywords dans la barre latérale, sous Dates : les mots-clés en usage
              (`KeywordList`, lus dans le catalogue et l'index Photos, jamais dans PhotoKit, suivis
              comme les années de Dates), en arbre. Un mot-clé ouvre `byKeyword`, une
              `CombinedLibrarySource` de plus, avec la portée `LibraryQuery.keywordScope` (le mot-clé
              et ses descendants, mots entiers, sans casse ni accents) : SQL du catalogue pour les
              dossiers, index Photos pour Photos (PhotoKit ne sait pas chercher par mot-clé).
            - [x] Ranger par glisser-déposer (demandé le même jour, « on passe au rangement des
              mots-clés par glisser-déposer ») : un mot-clé glissé sur un autre passe dessous, sur
              Keywords il revient en haut (ou « Move to Top Level » dans son menu). `KeywordOrganizer`
              range l'arbre et réécrit les photos de chaque bibliothèque en une étape annulable
              (`UndoableSteps`) : les anciens parents partent, sauf si un autre mot-clé de la photo
              est dessous, puis chaque mot-clé prend ses nouveaux parents
              (`KeywordTree.keywords(_:afterMoving:from:)`). Un parent donné seul ne se distingue pas
              d'un parent venu avec son enfant : il part aussi. Les sources ne réécrivent que les
              photos de leur listage par `write(_:)` : `KeywordRewriting` retrouve les photos par
              mot-clé là où chaque source les garde (le catalogue pour un dossier, l'index puis
              PhotoKit pour Photos), quel que soit le listage.
            - [ ] Renommer un mot-clé (partout, annulable) ; déposer des photos de la grille sur un
              mot-clé pour le leur donner.
            - Limite : l'arbre compare les noms tels qu'écrits, alors que la liste par mot-clé ignore
              la casse ; une photo marquée « tit » n'a pas les parents de « Tit ».
            - Bogue signalé par Michaël (« quand on ajoute un nouveau keyword sur une photo, il faut que
              la liste des keywords dans la barre latérale se mette à jour ») : vrai pour Photos
              seulement. `photosAssetKeyword` est une table `WITHOUT ROWID`, dont SQLite ne signale
              pas les changements : les observations de GRDB ne les voient pas. L'index les signale
              lui-même (`notifyChanges`) à chaque écriture, suppression comprise (cascade). Leçon :
              toute table sans rowid qu'une observation lit doit faire de même.
            - [x] Saisie, demandée par Michaël (« simplifier la saisie des keywords sur une photo pour
              voir facilement ceux qui existent déjà avec leur hiérarchie et les sélectionner +
              ajouter un nouveau »). Choix : jetons et arbre à cocher ; un nouveau mot-clé va « sous
              le mot-clé choisi » (sélectionné dans l'arbre), à la racine sinon. Le champ à jetons de
              l'import (`KeywordsEditor`) remplace le champ à virgules du panneau Info (grille et
              éditeur) : feuilles seules (`KeywordTree.leaves(of:)`), chemin dans les complétions et
              dans le menu du jeton, écriture à chaque jeton fait (`reportsWhileTyping` éteint).
              Donner une feuille donne ses parents, la retirer retire ceux qu'aucun autre mot-clé ne
              justifie, photo par photo (`AssetInfoModel.setKeywords(_:tree:)`). Le popover : l'arbre à
              cocher, parents d'un mot-clé donné cochés et grisés, un filtre qui sert aussi à ajouter
              (`KeywordOrganizer.add`, « New Keyword » dans Édition, avant d'écrire la photo).
              L'appli passe le vocabulaire aux champs par l'environnement (`KeywordVocabulary`).
              Pas de saisie d'un chemin tapé (`Animaux > Oiseaux`) : non retenue.
            - Reste à voir : un mot-clé que seules des photos supprimées dans Qaama portent apparaît
              encore (la liste ne retire pas `PhotosTrash`).
          - Réglages : première fenêtre « Settings » de l'appli (`SettingsView`), un volet
            General avec « Show a card or a camera when it is plugged in », actif par défaut.
            La fenêtre passe alors sur l'appareil dès qu'il est annoncé, jamais pour un
            téléphone (branché pour d'autres raisons).
          - Apparence (20/11/2026) : réglage « Appearance » (System, Light, Dark) en tête du
            volet General, `AppAppearance` dans `SettingsView.swift`. Appliqué par
            `NSApp.appearance` (nil pour le système) et non `preferredColorScheme`, qui ne
            touche que les fenêtres de sa scène (ni menus, ni alertes, ni panneaux d'ouverture,
            ni la fenêtre de réglages) et ne revient pas à l'apparence du système une fois
            posé. Appliqué depuis les deux scènes (`onChange(initial:)`), pour qu'un
            changement prenne même sans fenêtre principale ouverte.
            Cartes (même jour, captures de Michaël, macOS en clair et Qaama en sombre : la barre
            d'outils claire au-dessus de la carte, sombre dès que l'inspecteur est ouvert ; « je
            pense que c'est ça le problème »). La barre est transparente : c'est la carte, restée
            claire, qui se voit dessous ; avec l'inspecteur, un fond de fenêtre sombre la
            surmonte. Mesuré par sonde : MapKit suit l'apparence du système et ignore celle dont
            il hérite (`MKMapView` d'une `Map` en `aqua` sous `NSApp.appearance` sombre, comme
            un `MKMapView` nu ; ni l'apparence de la fenêtre, ni `colorScheme`, ni
            `-AppleInterfaceStyle` n'y changent rien) ; seule une apparence posée sur la vue
            elle-même compte. Options présentées : ce contournement, une carte refaite en
            `MKMapView`, ou laisser suivre le système ; Michaël a choisi le contournement.
            `mapFollowsAppAppearance()` (`MapAppearance.swift`) pose derrière la `Map` une vue
            vide qui retrouve dans la fenêtre le `MKMapView` au cadre le plus proche du sien et
            lui donne sa propre apparence, à chaque changement. Sonde : trois cartes côte à
            côte, les deux qui l'ont suivent sombre, clair, sombre, système ; la troisième reste
            sur le système. Posé sur la carte de la bibliothèque, celle du filtre de lieu et
            celle du panneau Info. Si un macOS futur dessine `Map` autrement, la carte suit
            simplement le système de nouveau. Vérifié dans l'appli par Michaël (« ça marche »).
            Reste un écart, laissé tel quel : au-dessus de la carte, la barre n'a qu'un flou
            léger inspecteur fermé, une bande sombre coupée net inspecteur ouvert (effet de bord
            « soft » puis « hard », choisis par le système). Michaël préférerait peut-être la
            bande partout, « à voir si c'est du bricolage ou pas. Si c'est du bricolage on laisse
            comme ça ». Sonde : l'effet appartient au `MKMapView` (son `NSScrollPocket`), et
            `.scrollEdgeEffectStyle(.hard, for: .top)` ne l'atteint pas sur une `Map` (style
            inchangé), alors qu'il change bien celui d'une `List` dans la même fenêtre. Le forcer
            demanderait de toucher une vue privée ou de peindre notre propre bande : laissé au
            système.
          - Pas vérifié dans l'appli : la saisie dans le champ à jetons (complétion, Retour,
            virgule), les mots-clés réellement écrits dans Photos, la fenêtre de réglages
            ouverte par le menu, la bascule à l'insertion d'une carte.
          - Préréglages d'import (20/11/2026), repris par Michaël après les avoir d'abord
            laissés de côté (« bien utile dans pas mal de cas ») : `ImportPreset` et
            `ImportPresetStore` (fichier JSON d'Application Support), menu « Preset » en haut
            de la feuille sur le modèle de l'export (nom du préréglage reconnu ou « Custom »,
            « Save Preset… », « Delete Preset »). Un préréglage garde destination et album,
            rangement, mots-clés, vidéos, seconde copie, éjection ; pas la suppression sur
            l'appareil, redemandée à chaque import. Feuille refondue le même jour sur ses
            retours : Organize et ses dossiers dans une seule zone, chemins à chevrons, badges
            clairs avec le nombre de photos dans un cercle plein.
          - Aperçu des dossiers de destination dans la feuille (jour et nombre de photos) ;
            pas de case pour décocher une journée.
          - Suppression sur la carte : menu contextuel et Image › Delete, après confirmation,
            sans annulation (seconde exception à « tout est annulable »). Vérifié sur la
            carte avec un fichier de test posé pour l'occasion : supprimé en 30 ms, le compte
            de fichiers de la carte est revenu à sa valeur de départ.
          - Pas vérifié dans l'appli lancée : tout ce qui précède à l'écran, et « Last
            Import » pour Photos (aucune photo créée dans la photothèque de Michaël).
          - Reste : cases pour décocher une journée, noter pendant la revue sur la carte,
            suppression après import, seconde copie, application de mots-clés et de
            préréglages à l'import, renommage, préréglages d'import, vidéos.
        - Vérifié : 36 tests avec un faux appareil ou sur les identifiants de rangée ; la vraie vue rendue hors écran sur la
          carte (sonde). Pas vérifié : l'appli elle-même lancée (une instance de Michaël
          tournait sur le même conteneur), donc le droit USB dans Qaama, la section de la
          barre latérale à l'œil, le retrait de la carte.
      - **MVP de l'import** (reste, après l'étape 1) :
        - cases à cocher, import vers un
          dossier, en arrière-plan : les photos apparaissent au fur et à mesure et on peut déjà
          travailler dessus ;
        - « nouvelles photos seulement » : les photos déjà importées restent visibles, grisées
          et décochées (nom, taille, date de prise de vue ; demande de garder une trace des
          imports) ;
        - rangement par date à destination, avec l'aperçu des dossiers qui seront créés et du
          nombre de photos dans chacun, une journée entière pouvant être décochée ;
        - éjecter la carte après l'import (case à cocher) ;
        - « Dernier import » dans la barre latérale.
      - **Sur la carte, avant l'import** :
        - clic droit « Delete » : suppression directe sur la carte, grisée avec une explication
          si la carte ou le fichier est verrouillé ;
        - double-clic : aperçu en grand, une grande vignette demandée à la taille de l'écran
          (mesuré : jusqu'à 4096 px). Le zoom à 100 %, qui demande de télécharger le fichier,
          n'est pas nécessaire (Michaël, 19/11/2026 : « le but est de voir l'image un peu plus
          grande que la vignette ») : seulement si c'est simple. Une visionneuse (zoom, flèches,
          supprimer, cocher), pas l'éditeur : une photo ne se modifie qu'une fois importée ;
        - noter et marquer pendant la revue : gardé en mémoire puis écrit dans le sidecar à
          l'import, les rejetées n'étant pas importées.
      - **Ensuite** :
        - destination Photos et album ;
        - suppression sur la carte après import, seulement une fois la copie vérifiée ;
        - seconde copie de sauvegarde vers un autre disque pendant l'import ;
        - appliquer à l'import : mots-clés, auteur et copyright, préréglage d'ajustements (une
          recette écrite dans le sidecar ; dépend des préréglages) ;
        - renommage par modèle (date, nom de la séance, numéro de séquence) ;
        - préréglages d'import (destination, rangement, renommage, options sous un nom) ;
        - ouvrir l'import à l'insertion d'une carte, en option dans les réglages.
      - **Écarté** (accord de Michaël) : conversion en DNG, aperçus 1:1 et « smart previews »
        (`PreviewCache` suffit), mode « déplacer » (copier puis supprimer après vérification
        est plus sûr), prise de vue connectée, dossier surveillé (les dossiers se rescannent
        déjà à chaque changement).
      - **Points qui demandent du soin** :
        - annulation : annuler un import vers un dossier met les copies à la corbeille ; toute
          suppression sur la carte est définitive (pas de corbeille), donc confirmation et pas
          d'annulation, seconde exception à « tout est annulable » après Photos ;
        - paires RAW + JPEG importées et supprimées comme une seule photo ;
        - fichiers annexes écrits par l'appareil (XMP, son, vignette vidéo) : les emporter à la
          suppression ou les laisser, à décider ;
        - carte retirée en plein import : pas de fichier à moitié copié ;
        - vidéos présentes sur la carte : les ignorer ou les copier, à décider ;
        - fichiers nommés hors de la convention des appareils, que l'appareil ne liste pas :
          accepté tel quel (Michaël, 19/11/2026).
      - Idées reprises de Lightroom Classic (de mémoire, sans l'avoir rouvert) : nouvelles
        photos seulement, aperçu de l'arborescence de destination, seconde copie, application
        à l'import, renommage, préréglages d'import. Noter pendant la revue et supprimer sur
        la carte vont au-delà de ce que proposent Lightroom et Photos.
- [x] Icône de l'appli (30/11/2026) : `Qaama/Resources/AppIcon.icon`, un document Icon Composer
      (fond en dégradé, calques SVG `Disc`, `Light`, `Blades`), branché par
      `ASSETCATALOG_COMPILER_APPICON_NAME`. Le système dessine le verre et tire les variantes
      sombre, claire et teintée des calques ; la variante sombre a son propre fond bleu nuit.
      - Demande de Michaël : « reprendre des couleurs pastel du ciel au-dessus des étendues de
        glace du Groenland quand le soleil [est] à peine levé », ou le ciel de la nuit éternelle,
        « d'un bleu profond et lumineux à la fois » ; « un logo rond, et un élément qui rappelle
        que c'est un logiciel photo ». L'icône de Preview comme point de départ, « mais le but
        n'est pas du tout de le reproduire ».
      - Six tours d'esquisses en SVG, rendues hors écran avant d'être montrées. Écartés par
        Michaël : le monogramme Q (« j'élimine définitivement »), les horizons et le
        « révélateur » sous verre (« ça fait trop bulle »), une seule lame bleu nuit dans le
        diaphragme pastel (son idée, annoncée par lui comme « pas terrible », confirmée au
        rendu : une part de camembert).
      - Retenu : le diaphragme dont le dégradé tourne d'une lame à l'autre, nuit en haut, aube
        en bas. Corrections de Michaël : « faire le centre un peu plus petit » (ouverture de 60
        à 48), puis retirer « l'espèce d'ombre en bas qui entoure le cercle » (ombre portée et
        biseau de la bague supprimés, ombre du groupe à `none` dans le document).
      - Leçons : macOS impose le carré arrondi, le rond vit donc dans le carré ; `ictool`
        (dans Icon Composer, à l'intérieur de Xcode) rend un `.icon` en PNG pour chaque variante,
        ce qui permet de vérifier le document sans ouvrir l'appli ; les dégradés des SVG sont
        conservés ; les lames sont dessinées en retrait plutôt qu'avec un trait blanc, pour
        que le verre suive leur vrai contour ; xcodegen 2.46 reconnaît le `.icon` sans réglage.
- [x] Page d'accueil du site (30/11/2026) : `site/`, un projet Astro autonome (son propre
      `package.json`), en site statique, une page, textes en anglais tirés de
      `docs/FEATURES.md` (`site/src/data/content.ts`). Le logo et le favicon sont composés à
      la compilation depuis les calques de `AppIcon.icon`, sans copie. Pas encore de lien de
      téléchargement, de prix ni de captures d'écran.
      - Demande de Michaël : « quelque chose de lumineux : dominante blanche, jaune pâle,
        rosé. La clarté de l'aube sur la banquise plutôt que la nuit ; le bleu nuit seulement
        en touche », « sobre et calme », « pas d'effets de verre, de reflets ni d'ombres
        marquées », pas de photo du Groenland pour l'instant.
      - Trois directions rendues avant de construire (le ciel d'aube centré, l'icône en très
        grand et ses six lames, une page blanche avec un curseur de l'aube à la nuit).
        Retenue : la première. Remarque de Michaël sur l'ensemble : « ça manque un peu
        d'originalité mais il ne faut pas trop en faire ».
      - Slogan retenu parmi cinq propositions : « Develop every light, from polar night to
        midnight sun. », pour le lien voulu par Michaël entre la lumière, la photo et le nom
        (lumière éternelle l'été, lumière cherchée dans la nuit de l'hiver).
      - Écartés par Michaël : la banquise dessinée sous l'horizon (fissures entre les
        plaques : « une impression de toile d'araignée », idée abandonnée) ; les titres en
        serif (« un peu trop vu et revu ») ; le sans très fin puis l'extra-gras (« un peu
        lourd ») : titres en demi-gras, une seule famille (Hanken Grotesk).
      - Couleurs reprises de 24 photos du Grand Nord fournies par Michaël (30/11/2026) : la
        neige à l'ombre y est pervenche, le chaud ne tient que dans une bande au ras de
        l'horizon, le bleu sombre est moins saturé que celui de l'icône. Trois versions
        rendues côte à côte (la page d'aube, une variante froide, une mixte). Retenue par
        Michaël : la mixte, ciel bleu pâle en haut, blanc cassé, jaune pâle puis rose, et
        titres en bleu nuit plus sourd (`#1b2a5c`). Ses corrections : « resserrer un peu
        l'effet soleil au centre », et arrêter le dégradé sur le rose, « pas à ce qui
        redevient orangé ».
      - Tableau comparatif avec Photomator et Photos, demandé par Michaël, « pour être
        honnête » aussi sur ce qui manque (vidéos, iPhone et iPad, redressement automatique).
        Ses corrections : pas de colonne Qaama en surbrillance, tableau centré aux colonnes
        étroites, coches blanches sur un disque pastel (« même si ça casse un peu
        l'accessibilité »), en couleur pour Qaama et à saturation 0 pour les autres ; Frame
        existe dans Photomator.
      - À vérifier avant publication : trois cases remplies d'après les libellés en clair
        des deux applis, où l'absence d'un libellé n'est qu'un indice (import depuis un
        appareil et préréglages d'export chez Photomator, albums d'une photo dans Photos),
        la mention des marques, et les réponses de la section Questions sur la
        confidentialité et les formats RAW.
      - Leçons : un style d'une page Astro ne s'applique pas à la racine d'un composant
        enfant (envelopper le composant dans un élément de la page) ; `pkill -f "astro
        preview"` ne trouve pas le processus, lancé comme `astro.mjs preview` : un aperçu
        est resté ouvert toute une séance. Arrêter l'aperçu par son port :
        `lsof -ti tcp:<port> | xargs kill`.
- [x] Grille des détails du site (03/12/2026) : « In the details », quatre colonnes
      (Getting around, Sorting a shoot, Editing, Sending out) de lignes courtes, chacune
      avec une icône, un nom et une phrase ; données `details` de
      `site/src/data/content.ts`, composant `Details.astro`, icônes Lucide (`lucide-static`,
      licence ISC). Inspirée d'un exemple fourni par Michaël, qui veut mettre en avant « aussi
      bien les grandes [fonctionnalités] que les petits détails qui font la différence ».
      - La phrase est toujours visible sous le nom, pas dans une bulle au survol, qui
        n'existe pas sur téléphone. La section déborde de la largeur du texte pour tenir
        quatre colonnes, deux sous 1 100 px, une sous 640 px.
      - Les raccourcis clavier, d'abord affichés en touches comme dans l'exemple, ont été
        retirés. Michaël : « ça sert à rien d'afficher les raccourcis clavier je pense ».
      - Ajustements et masques laissés de côté : Michaël veut d'abord revoir leur design.
      - À suivre : les grands encarts avec captures (bibliothèques Photos et dossiers, import
        d'une carte, carte de toutes les bibliothèques, export, non destructif et annulation),
        qui remplaceront la grille « What it does today ».
      - Leçon : Chrome headless ne descend pas sous 500 px de large environ, une capture à
        390 px est tronquée ; capturer la page dans une `iframe` de 390 px.
- [ ] Refonte du site en site de logiciel (25/12/2026), à la demande de Michaël : « un site web qui
      fasse très "logiciel" », dans le principe du site de Photomator de l'époque, « plutôt épuré,
      mais en gardant les couleurs de Qaama », avec des captures : « peut-être quelques unes sur
      la page d'accueil, et ensuite sur une page de features dédiée ».
      - [x] Accueil : barre de navigation, le slogan en titre sur le ciel d'aube, la fenêtre de
            l'appli à cheval sur l'horizon, puis une idée et une capture à la fois (bibliothèque,
            masques, historique, import et carte). Remplace « What it does today ».
      - [x] Page `/features` : neuf sections (une phrase, une capture, des points), puis la grille
            des détails et le tableau comparatif, qui quittent l'accueil.
      - [x] Emplacements de captures (`Screenshot.astro`, noms dans `site/src/data/shots.ts`) : un
            PNG déposé dans `site/src/assets/screenshots/` remplace le cadre provisoire ; la
            compilation nomme ceux qui manquent.
      - [x] Les captures, prises par Michaël avec des photos publiables (consignes dans le
            `README.md` du dossier) : les treize sont en place (30/12/2026).
            Choix de Michaël (25/12/2026) : toutes en mode clair, plutôt qu'en sombre.
            Noms privés retirés des images à sa demande (deux filtres enregistrés, un dossier
            renommé « Mariage ») ; l'export est recadré sur sa feuille. Celle de l'import montre la
            grille d'une carte sans la feuille d'import, qui grise toute la fenêtre.
      - [x] Captures en WebP sans perte (`npm run shots`, qui vérifie l'égalité des pixels avant
            de supprimer le PNG).
      - [x] Onglets de l'export (30/12/2026). Michaël : « Tu trouves que c'est dommage qu'on puisse
            pas montrer le contenu de tous les onglets ? », puis « je ne sais pas si les gens verront
            que le screenshot est cliquable d'un coup » : de vrais boutons au-dessus de la capture
            (`ShotTabs.astro`, des boutons radio, sans script), et les onglets dessinés dans
            l'image répondent aussi.
      - Tableau comparatif corrigé (30/12/2026), vu par Michaël : « Photomator n'affiche pas du tout
        les vidéos », la ligne Videos disait le contraire.
        Le même jour, il a confirmé les autres cases de Photomator qui pouvaient prêter à doute :
        import d'un appareil, carte, lieu, albums d'une photo, Dehaze et préréglages d'export
        (non), renommage (suffixe seulement), puis les albums d'une photo : « n'existe que dans
        Qaama », comme le tableau le disait déjà.
      - Fenêtre d'export (30/12/2026) : les captures ont montré des libellés en double (« Pixels
        Pixels », « Start at Start ») et une phrase fausse sur les métadonnées des photos de Photos ;
        corrigés dans l'appli, et dans `export-format` et `export-files` (la photo d'origine est
        gardée, pour que les quatre onglets montrent la même).
      - [x] Mise en ligne (30/12/2026) : https://qaama.app, un Worker Cloudflare à fichiers statiques,
            publié à la main par `npm run deploy` depuis `site/` (un push ne publie rien).
      - [x] Rubrique des petites attentions (idée de Michaël, 30/12/2026) : « montrer toutes les
            petites features qui montrent que le logiciel est bien pensé avec des mini-screenshots
            pour chaque, et qui différencient Qaama de Photos ou Photomator ». Retenu avec lui :
            peu de captures (huit à dix), des cartes de tailles variées, « le gros plan sur le seul
            élément utile » ; trois ou quatre cartes sur l'accueil, toutes sur la page Features, la
            grille « In the details » restant dessous pour le reste (mode sombre, notes…). Ne dire
            « seulement dans Qaama » que de ce qui est vérifié.
            - Sélection : albums d'une photo ; hiérarchie de mots-clés ; filtre des albums et des
              dossiers ; Go to Month ; filtres enregistrés ; Show in Finder ; annulation nommée ;
              copier et coller un lieu ; décaler l'heure d'une série.
            - Ajouts tirés du changelog (30/12/2026) : Show in All Photos (réuni avec Show in Finder,
              voisins dans le même menu), Keep Only JPEG, et glisser des photos d'Apple Photos vers un
              dossier sans rien perdre. Onze cartes, puis douze avec les zones
              cramées : s'arrêter là.
            - Premier jet : `CloseUps.astro`, d'abord visible avec le seul serveur de développement.
              Michaël : « Les captures sont elles nécessaires ? Ce que tu as fait est pas mal déjà. »
              Donc interface dessinée en HTML, avec de vraies photos ; en échange, ses libellés se
              vérifient dans le code de l'appli (trois dessins sur neuf étaient faux au premier jet).
            - Publiée le 30/12/2026 : quatre cartes sur l'accueil (albums, mots-clés, heure, sortie
              d'Apple Photos), les onze sur Features. « In the details », devenue « And a few more », a
              perdu ce que les cartes et les onglets de l'export montrent déjà.
      - Tableau comparatif complété depuis le changelog (30/12/2026), à la demande de Michaël :
        « l'historique d'édition n'existe que dans Qaama ». Douze lignes ajoutées, dont deux où Qaama
        est en retard (roues de couleur, photos HDR), pour rester honnête.
        - Corrigé : Darkroom importe d'une carte (le tableau disait non).
        - Sources : l'aide de Darkroom (`darkroom.co/llms-full.txt`), où « History » n'est qu'annuler,
          rétablir et réinitialiser ; les libellés en clair de Photomator et de Photos.
        - Confirmé par Michaël dans les applis : Photomator n'a ni historique, ni correction de la
          date, ni auteur à l'export (le filigrane, oui) ; ni lui ni Photos ne supprime le seul RAW
          d'une paire.
        - Les roues de couleur viendront bientôt dans Qaama (Michaël : « On va bientôt faire le
          "Color wheels" je pense ! ») : passer alors la ligne « Color wheels » à oui.
        - Zones cramées ou bouchées montrées sur la photo : ligne et carte ajoutées à la demande de
          Michaël. L'aide de Darkroom décrit ces zones en rouge et bleu sur la photo, images d'iPhone à
          l'appui ; vérifié par Michaël sur Mac, « Show Clipping Indicators » n'ajoute qu'une mention à
          l'histogramme (« Histogram only »). Photomator et Photos : aucun libellé.
      - La page archivée de Photomator n'a pas pu être relue par l'agent (archive.org bloqué) : la
        structure suit le principe demandé, pas une étude de la page.
      - Bouton « See the features » dès le haut de l'accueil (30/12/2026) : Michaël voulait « un lien
        plus visible vers Features ».
- [x] **Journal des modifications** (02/12/2026) : `CHANGELOG.md`, en anglais, jour par jour
      depuis le 29/10/2026, repris des commits et rangé par rubrique (Library, Editor, Export,
      Import, App, Fixes). La règle est dans `AGENTS.md` : on le met à jour avec ce
      qu'on livre. Le site web en est exclu (Michaël : « je pense qu'on peut exclure les
      changements liés au site Web ») : le journal ne parle que de l'application.
      - Directions de Michaël : « à terme, je pense qu'on fera par numéro de version, mais pour
        le moment par jour, c'est très bien » ; « le changelog est fonctionnel et non
        technique » : il ne faut pas hésiter à regrouper plusieurs commits en une entrée, ni à
        découper un commit en plusieurs lignes. Le classement par rubrique venait de l'agent ;
        Michaël l'a approuvé.
      - Effet : la première version reprenait presque mot pour mot les sujets des commits. On l'a
        réécrite du point de vue de l'utilisateur : le travail sans effet visible (refonte,
        tests, plan, benchmark) est retiré, et une accélération ou une correction est décrite
        par ce que l'utilisateur constate (« des centaines de photos notées en une fraction de
        seconde » plutôt que « écrire les décisions d'une sélection d'un coup »).
- [x] **Rouvrir là où on était** (30/11/2026). Question de Michaël : « Tu penses que ça
      vaudrait le coup de faire en sorte que quand on quitte / rouvre l'appli on se retrouve
      au même endroit (même album ou même dossier) ? » Trois niveaux proposés, son arbitrage :
      « Entièrement d'accord avec tes 3 choix. »
      - Fait : l'entrée de la barre latérale (album, dossier, sous-dossier, filtre
        enregistré, import, carte) est retenue à chaque changement (`LastLibrary`, dans les
        préférences) et la fenêtre s'ouvre dessus. Un appareil branché ou Recently Deleted
        ne sont pas retenus : l'entrée d'avant reste. Une cible disparue (album supprimé
        dans Photos, dossier retiré) cède la place à Photos, une fois que le catalogue ou
        la liste des albums peut le dire (`LibraryCatalog.holds`, nil tant qu'on ne sait
        pas : la colonne reste vide, ou « Loading albums… », au lieu d'afficher « Folder
        Removed » le temps du chargement).
      - Préférences plutôt que restauration d'état du système (`@SceneStorage`) : celle-ci
        dépend du réglage « Fermer les fenêtres à la fermeture d'une app », activé par
        défaut. Michaël : « ok pour les préférences si c'est mieux ».
      - `LibrarySelection` est passé de l'appli à LibraryKit pour être testé.
      - Leçon : les albums n'étaient listés que par une vue de la photothèque
        (`PhotosLibraryView`) ; une fenêtre qui s'ouvre sur un album n'en a pas.
        `PhotosAlbumList.request()` demande l'accès puis liste, et sert aussi aux filtres
        enregistrés sur un album (`AlbumsWaitingView`).
      - Retour de Michaël au premier essai : « Je me suis mis dans un sous-dossier d'un
        dossier physique […] au restart, je suis tombé sur le dossier parent, et non le
        sous dossier ». Le sous-dossier était bien retenu et relu (préférence vérifiée, et
        test `openedOnASubdirectoryItListsOnlyIt` : la source ne liste que lui), mais la
        barre latérale laissait son dossier replié, et le titre de la fenêtre est celui du
        dossier. `OutlineGroup` garde ses dépliages pour lui : remplacé par
        `SidebarOutline` (des `DisclosureGroup` dont la barre latérale tient l'état), qui
        ouvre les lignes au-dessus de la sélection quand elle vient d'ailleurs, et quand
        elle finit par être listée (les sous-dossiers arrivent avec le scan). Vaut aussi
        pour un album ouvert depuis le panneau Info. Confirmé par Michaël à l'essai suivant
        (« désormais ça marche ») ; pourquoi un sous-dossier sans enfant s'ouvrait bien
        avant la correction reste inexpliqué.
      - Limites : un sous-dossier disparu n'est pas détecté (il faudrait scanner le
        dossier), sa vue s'ouvre vide ; la barre latérale ne défile pas jusqu'à la ligne
        sélectionnée (elle défile et retient ses dépliages depuis : voir plus bas).
- [x] **Retrouver sa position dans la grille au relancement** (30/11/2026). Demande de
      Michaël, une fois l'entrée de la barre latérale retenue : « et peut-être garder la
      position (avec la date) ? »
      - S'appuie sur ce qui ramenait déjà la grille à sa place au retour d'un album
        (`GridPlace`, `LibraryArrival`) : la place est celle de la première vignette entière
        (photo, rang, décalage), à laquelle s'ajoute la date de la photo.
      - Enregistrée dans les préférences (`LastLibrary.Place`, avec la bibliothèque qu'elle
        concerne) quand l'appli quitte et chaque fois qu'elle passe à l'arrière-plan, au
        cas où elle ne quitterait pas proprement (arrêt depuis Xcode). Pas à chaque
        défilement.
      - À l'ouverture : la photo est cherchée par son identifiant ; si elle n'est plus
        listée, la grille va aux photos de la date la plus proche
        (`DateTimeline.row(nearest:)`, dans son mois ou le mois listé le plus proche), et
        sinon à son ancien rang.
      - Pas retenu : la carte, un groupe ouvert depuis la carte, la photo ouverte dans
        l'éditeur (volontairement : surprenant au lancement, et l'original d'une photo de
        Photos peut devoir redescendre d'iCloud ; la grille revient à la place qu'elle
        avait sous l'éditeur). Les filtres et le tri ne sont pas retenus non plus : la
        grille rouvre non filtrée, sur la même photo.
      - À vérifier à l'usage, non vu à l'écran par l'agent : la reprise dans la photothèque
        Photos quand ses dates sont encore en cours de lecture (chronologie incomplète,
        dont les sections changent sous la grille).
- [x] **Chaque bibliothèque garde sa place dans la fenêtre** (30/11/2026). Idée de Michaël :
      « se rappeler dans quel album on était quand on passe d'Apple Photos à un dossier
      physique », et l'inverse. Réponse : pas sous cette forme (chaque ligne de la barre
      latérale est une destination, « Photos » ne doit pas mener au dernier album), mais deux
      choses répondent au besoin : la place de chaque bibliothèque, puis Précédent / Suivant.
      Son arbitrage : « Très bien pour les 2. Pars sur le 1 pour commencer ».
      - La vue d'une bibliothèque note où est sa grille quand elle disparaît, ou quand son
        entrée change sous elle (la vue d'un dossier sert à ses sous-dossiers) ; la fenêtre
        garde ces places par entrée de la barre latérale (`LibraryArrival.leave`), le temps
        de la fenêtre, et la grille la reprend à l'arrivée. Seule la dernière passe d'un
        lancement à l'autre.
      - Une grille déjà partie ne sait plus lire sa place (ses cellules ont pu disparaître
        avant elle) : `GridPlaceKeeper.last` garde celle du dernier changement de rangées, à
        une rangée près.
      - La source d'un dossier liste encore le sous-dossier quitté un instant après le clic :
        `FolderLibrarySource.listedFolderPath` dit de qui est le listing, et la grille
        n'est replacée qu'une fois le bon arrivé (`listingIsCurrent`). Vaut aussi à
        l'ouverture de l'appli sur un sous-dossier.
      - Non vu à l'écran par l'agent. Un sous-dossier jamais visité garde le comportement
        d'avant (la grille reste où elle était dans le listing précédent).
- [x] **Précédent / Suivant dans la fenêtre** (30/11/2026), comme le Finder : accepté par
      Michaël après la place par bibliothèque (« Pars sur le 2 maintenant »).
      - `VisitHistory` (LibraryKit, testé) remplace `VisitTrail` : chaque changement de
        bibliothèque fait autrement que par Précédent ou Suivant est un pas en arrière de
        plus et efface ce qui était devant ; 50 pas gardés ; une bibliothèque disparue
        entre-temps (album supprimé, carte débranchée) est enjambée.
      - Un album ouvert depuis le panneau Info garde en plus l'état de ce qu'il a quitté
        (sélection, éditeur ouvert), comme avant ; les autres pas retrouvent leur grille
        par la place gardée par bibliothèque.
      - Barre d'outils : deux boutons ‹ › toujours là, grisés quand ils ne mènent nulle
        part, à la place du bouton Back qui n'apparaissait que pour un album ouvert depuis
        le panneau Info. Menu View : Back (⌘[) et Forward (⌘]).
      - Précédent reste hiérarchique : il ferme d'abord l'éditeur, ou quitte un groupe de
        la carte, avant de changer de bibliothèque ; Suivant est désactivé dans ces deux cas.
      - Sur un appareil branché, les deux boutons sont aussi dans la barre d'outils (ajoutés
        ensuite, à la demande de Michaël), sauf par-dessus une photo affichée en grand.
      - Limites : rien sur les écrans « Album Removed » et semblables ;
        l'historique ne passe pas d'un lancement à l'autre. Non vu à l'écran par l'agent.
- [x] **Show in All Photos** (23/12/2026), à essayer. Idée de Michaël : « quand on a des filtres
      actifs, ça serait utile d'avoir un menu contextuel "Show in all photos" pour retourner à un
      mode sans filtre avec la photo en question pré-sélectionnée dans le flux général ». Retour
      compris, son arbitrage : « Oui ça serait bien avec le retour ».
      - Proposé partout où la grille montre une partie d'une bibliothèque (filtres, recherche,
        album, sous-dossier, filtre enregistré, import, période, mot-clé, groupe de la carte).
        `LibraryCatalog.wholeLibrary(of:)` dit où mène chaque entrée ; là où les photos viennent
        de plusieurs bibliothèques, c'est demandé à la source au clic
        (`LibrarySource.wholeLibrary(of:)`), jamais par cellule : le titre est alors générique.
      - Les filtres sont coupés par l'interrupteur du panneau, pas décochés
        (`LibraryFilterPanels.showWhole`), en un seul changement de requête.
      - Retour dans la même bibliothèque : `VisitHistory` accepte un pas vers l'endroit où l'on est
        s'il a été quitté par un lien, et garde aussi l'état quitté par Précédent et Suivant.
        `LibraryPlace` porte maintenant les filtres (`ListingNarrowing`) et la grille ou la carte.
      - La grille ne va à la place demandée qu'une fois la requête appliquée
        (`AssetGridView.restorePlace`) : la rangée serait sinon celle de l'ancien listing.
      - Défaut trouvé au passage : une bibliothèque tissée (All Files, Dates) se disait à jour dès
        que ses membres l'étaient, avant d'avoir tissé leurs listings (`wovenQuery`).
      - Vérifié hors écran : `whole-library` (vraie fenêtre, menu contextuel, boutons ‹ ›, dossier
        et sous-dossier) et `arrival/shown-whole` (74 000 photos, mois lus en retard) du banc des
        vues. Non vérifié : la vraie photothèque, les albums et les filtres enregistrés.
      - Limites : pas proposé dans l'éditeur ; un filtre enregistré modifié sans être mis à jour
        peut revenir tel qu'il est enregistré. Écarts du banc antérieurs à ce changement (mêmes
        chiffres sur le commit d'avant) : `arrival/kept-place-moved` décalé d'une rangée une fois
        sur trois, `selection/outgoing-photos-all` à 75 ms contre 21 dans la référence.
- [x] **Dépliages de la barre latérale retenus au relancement** (30/11/2026). Michaël :
      « Faudrait-il garder en mémoire quand on quitte le logiciel l'état des dossiers /
      albums dépliés ? Je pense que ça pourrait être bien ». Les lignes ouvertes
      (`SidebarOutline`) sont écrites dans les préférences à chaque changement
      (`SidebarExpansion`) et relues à l'ouverture ; la branche de la sélection s'y ajoute
      comme avant. Les identifiants de lignes disparues ne sont pas purgés (on ne peut le
      savoir qu'une fois albums et dossiers listés, et ils ne coûtent rien). Non vu à
      l'écran par l'agent.
      - Dans la foulée, Michaël : « il faudrait peut-être juste scroller dans la barre
        latérale pour que ce qui est actuellement sélectionné après redémarrage soit
        visible à l'écran ». La barre latérale défile jusqu'à la ligne sélectionnée une fois
        qu'elle est listée (`ScrollViewReader`) : au milieu la première fois (l'ouverture),
        ensuite du strict nécessaire, pour ne pas déplacer une ligne qu'on vient de
        cliquer. Vaut aussi pour un album ouvert depuis le panneau Info et pour Précédent /
        Suivant. À vérifier à l'écran : que `scrollTo` atteint bien une ligne rangée dans
        des `DisclosureGroup`, que les 100 ms laissées aux dépliages suffisent, et que le
        `ScrollViewReader` ne change rien au bord estompé sous la barre d'outils.
- [x] **Sections de la barre latérale repliables** (2/12/2026). Michaël : « Ce serait bien
      pratique de pouvoir replier la section des derniers imports dans la barre latérale de
      gauche », puis « Oui, fais-le pour toutes les sections ». `Section(isExpanded:)` du
      système (chevron au survol de l'en-tête) ; les sections repliées sont gardées à part des
      lignes ouvertes (`SidebarExpansion.collapsedSections`), une section étant ouverte tant
      qu'on ne l'a pas repliée. Une bibliothèque sélectionnée d'ailleurs (ouverture de l'appli,
      import terminé, carte branchée) rouvre sa section.
      - Michaël : « pour Folders on pourrait avoir un petit bouton + pour ajouter une nouvelle
        source locale en bout de ligne ? Ça donnerait davantage le contexte que tout en haut ».
        Leçon de sonde : le chevron d'une section repliable occupe le bout de l'en-tête, caché
        hors survol, et SwiftUI ne laisse pas l'en-tête lui réserver la place : un « + » posé
        là passe dessous. Trois options présentées (décalage fixe de 28 pt, ligne en fin de
        section, section non repliable) ; Michaël a retenu la ligne « Add Folder… » en fin de
        section. Le bouton quitte la barre d'outils ; File › Add Folder…, qui manquait, est
        ajouté. Le clic sur la ligne reste à vérifier à l'écran.
- [x] **Filtre des albums dans la barre latérale** (2/12/2026). Michaël : « Tu penses pouvoir
      mettre une petite case de recherche pour filtrer sur le nom des albums dans la sidebar ? ».
      Un champ de recherche système (`SearchField`, petit, sans prendre le clavier) en première
      ligne sous « Albums » ouvert : il dit ce qu'il filtre, et reste hors du `ForEach` des
      albums pour ne pas décaler l'index d'un album déposé entre deux lignes. L'arborescence est
      réduite par `PhotosAlbumSearch.tree(_:filteredBy:)` (même règle que la recherche Add to
      Album : chaque mot dans le titre ou un dossier parent, sans casse ni accents), dossiers
      vides retirés. Les dossiers trouvés s'affichent ouverts sans entrer dans les dépliages
      retenus (`SidebarExpansion`) ; l'ouverture vers la sélection se calcule sur l'arborescence
      complète, si bien qu'un album cliqué pendant le filtre est à sa place une fois le champ
      vidé. Retour ouvre le premier album trouvé. Le bouton d'effacement passe désormais aussi
      par l'action du champ.
      - Michaël : « Je tape quelques caractères dans la case de recherche, puis je les efface un
        à un, quand il reste zéro caractère, l'appli plante. » Assertion de SwiftUI
        (`ViewListTree.visitItem`, appelée par `NSOutlineView` pendant `collapseItem`) : vider le
        champ refermait d'un coup tous les dossiers ouverts par le filtre. Leçon de sonde
        (macOS 27.2) : la liste de barre latérale plante quand une même mise à jour referme une
        dizaine de dossiers (cinq passent), avec ou sans changement de leur contenu ; un seul,
        même hors écran ou avec ses sous-dossiers, passe. Correctif : les lignes filtrées ont
        leurs propres identifiants (`SidebarItem.filteredID`), si bien que SwiftUI retire les
        lignes du filtre et remet l'arborescence, sans rien refermer ; la sonde, qui plantait
        à tous les coups avec les identifiants des albums, passe. Pendant le filtre, un album ne
        se dépose plus entre deux lignes (l'index serait celui des albums trouvés, pas celui du
        dossier), seulement sur un dossier.
- [x] **Tri des albums** (25/12/2026), à essayer. Michaël : « Ajouter une fonction pour le tri
      des albums (clic droit -> Sort -> By Name, By Date modified, By Custom Order, comme sur
      Apple Photos) ». Menu contextuel de la ligne Albums et des dossiers d'albums, un tri par
      niveau (`PhotosAlbumOrder`), gardé dans les préférences.
      - PhotoKit ne donne ni ne change le tri choisi dans Photos : celui de Qaama est à lui, et
        ne fait qu'afficher ; l'ordre manuel de Photos n'est jamais réécrit. Rien à annuler, donc.
      - `PhotosAlbumList.tree` est l'arborescence triée : les menus Add to Album et la recherche
        suivent. La date est `PHCollection.modificationDate` (macOS 26) ; pour un dossier, la
        sienne, pas celle de ses albums. Dossiers et albums sont mélangés dans le tri.
      - Dans un niveau trié par nom ou date, un album déposé entre deux lignes va dans le dossier,
        sans place précise ; déjà dedans, il ne bouge pas.
      - Vérifié : 5 tests (`PhotosAlbumOrderTests`) ; sonde de la vraie barre latérale (40 dossiers
        ouverts, 800 albums) : 18 changements de tri sans plantage, sélection conservée, 0,1 à
        0,2 s chacun en Debug. Non vérifié à l'écran : le sous-menu lui-même, et que la date de
        PhotoKit donne le même ordre que Photos.
- [x] **Sort et Filter dans une même capsule** (2/12/2026). Michaël : « C'est possible tu
      penses de mettre ces deux boutons de la toolbar au sein du même groupe ? ». Leçon de
      sonde (macOS 27.2) : un `Menu` qui montre son indicateur garde sa propre capsule et
      sépare aussi ses voisins ; `ToolbarItemGroup` n'y change rien, et un `ControlGroup` ne
      s'affichait pas. Retenu : `.menuIndicator(.hidden)` sur Sort et un `ToolbarSpacer(.fixed)`
      avant la paire, pour que le bouton du mois garde sa capsule. Le chevron du menu
      disparaît. Espaceur retiré ensuite : avec lui, le bouton carré / photo entière juste
      avant ratait la plupart des clics en fenêtre étroite (voir plus bas). Trouvé par
      bissection avec Michaël : version du matin, puis sans le regroupement, puis sans
      l'espaceur, chaque fois « ça marche à tous les coups ». Mesuré par les cadres des capsules dans une vraie `App` (le verre ne se
      capture pas), pas vu à l'écran.
      - Michaël, sur la barre d'outils entière : « Tu penses que d'autres éléments devraient
        être réorganisés ? ». Proposé et retenu (« On tente le 1 ») : le bouton carré / photo
        entière dans la capsule du curseur de taille. Leçon de sonde : rien ne les séparait
        sinon le symbole dessiné, une vue (`Shape`) comme étiquette, qui vaut à l'élément sa
        propre capsule ; le même dessin en `Image(size:)` (ou en `NSImage` modèle) rejoint la
        capsule voisine. Abandonné : dans la capsule partagée, Michaël devait cliquer plusieurs
        fois (« les 2/3 ont raté »), surtout fenêtre étroite (« quand la fenêtre est grande, les
        clics marchent beaucoup plus souvent »). Un journal du réglage a montré que les clics
        ratés n'atteignaient jamais le bouton, alors que `hitTest` le trouvait sur toute sa
        largeur ; curseur et bouton en un seul élément (`HStack`), plus aucun clic ne passait.
        Retour au bouton d'origine, seul dans sa capsule. Leçon : ne pas réunir un curseur et un
        bouton dans une capsule de la barre d'outils. Mais le bouton d'origine ratait encore :
        la cause était ailleurs, l'espaceur fixe posé juste après lui pour Sort et Filter.
        Leçon : un `ToolbarSpacer(.fixed)` voisin d'un bouton peut lui faire perdre ses clics
        quand la barre est serrée ; n'en mettre que là où le système ne sépare pas déjà.
      - Sur le bouton du mois : « il faudrait voir si on pourrait faire ça sous une autre
        forme. Il s'agit un peu d'un "go to" ». Proposé : le libellé du mois répète le
        sous-titre de la fenêtre ; une icône `calendar` dans la capsule de Précédent / Suivant
        (la famille « Aller » du Finder, et l'ordre du menu View). Retenu par Michaël (« Ok pour
        le choix A. Ok pour laisser grisé en mode carte ») : grisée à côté de la carte, le mois
        du haut de la grille dans son infobulle. Puis : « Possible de mettre un séparateur entre
        (précédent / suivant) | calendrier ? ». Un `Divider` dans le `ControlGroup` devient un
        trait horizontal de 10 × 1 pt, rien de visible : pas de séparateur dans une capsule.
        Retenu (« Ok pour la 1 (2 capsules) ») : le calendrier dans un `ControlGroup` à lui seul,
        juste après Précédent / Suivant ; seul dans un `ToolbarItem`, il partait au bord gauche
        de la barre ou dans la capsule du curseur. Sonde : le popover se centre sur lui. Pas vu
        à l'écran.
- [x] **Favori : le marquer, de partout** (3/12/2026). Michaël : « Tu penses que ça serait bien
      d'ajouter un bouton (type toggle) "Favori" (coeur) + "Pick / reject" dans la toolbar (peut-être
      à côté de Share + Rotate dans la même bulle) ? Ca pourrait être utile pour la
      "discoverability" de ces fonctions ». Constat : le favori n'était que lu (badge, filtre),
      jamais modifiable, et les dossiers n'en avaient pas. Proposé : le cœur seul dans la bulle,
      Pick / Reject restant dans l'inspecteur, les menus et les raccourcis (la barre est déjà
      pleine et déborde en fenêtre étroite), plus un cœur au survol des vignettes comme dans
      Photos. Michaël : « Oui, vas-y, favori dans le sidecar pour les dossiers. Et oui il faut
      vraiment faire la fonction d'ajout / suppression aux favoris (inclure dans le menu + clic
      droit). Et oui pas bête pour le survol ».
      - `AssetChange.favorite` et `LibraryDecision.favorite`, capacité `.favorite` : Photos écrit
        `PHAssetChangeRequest.isFavorite` dans la même transaction que les notes ; un dossier
        écrit `"favorite": true` dans le sidecar, recopié dans le catalogue (migration
        v12-favorite, colonne `isFavorite` indexée), ce qui donne aussi le filtre Favorites aux
        dossiers. Annulable comme les autres décisions (« Favorite »).
      - Image › Favorite (touche point, comme Photos), en tête des décisions du clic droit de
        la grille et de l'éditeur ; « Unfavorite » quand toutes les photos visées le sont, une
        sélection mixte devient favorite. Bouton cœur entre Share et Rotate Left, dans la grille
        (sélection) et dans l'éditeur.
      - Le cœur des vignettes passe au coin bas gauche, comme dans Photos : plein sur un favori,
        vide au survol, cliquable, sur cette photo seule. Posé en `overlay` *après* les gestes de
        la cellule, si bien qu'un clic dessus ne sélectionne ni n'ouvre la photo ; la vignette
        lui laisse sa place (symbole caché). Benchmark des vues (grille) mesuré sur HEAD et après,
        même machine : identique au bruit près (ex. `grid-only/menu-closed` 26,9 ms des deux
        côtés ; la référence enregistrée est plus rapide ce jour-là pour les deux).
      - À vérifier à l'écran : le clic sur le cœur au survol (ni sélection ni ouverture), son
        alignement avec les autres marques, et la touche point dans la grille et l'éditeur.
- [x] Audit qualité et performance de tout le code (1/12/2026). Michaël : « Devrait-on lancer
      un agent pour la qualité / performance du code sur le projet global ? ». L'agent
      propose plutôt un audit découpé en six zones (rendu, éditeur, deux moitiés de
      LibraryKit, bibliothèque et éditeur de l'appli), contre les règles d'AGENTS.md, chaque
      constat revu par un second agent chargé de le réfuter ; Michaël valide (« Tu peux faire
      au fur et à mesure, mais avec quelques uns en parallèle »). 68 constats, 62 retenus,
      dont une vingtaine de défauts vérifiés. Puis : « Corriger les bugs et problèmes de
      performance principaux, par groupes cohérents, un commit pour chaque. » Les constats de
      performance non mesurés attendent un banc de mesure (proposé, pas commencé).
      - Rendu : trois images dépendant des curseurs étaient mises en cache ou floutées sans
        tenir les bords. L'image retouchée était marquée `insertingIntermediate(cache: true)`
        même quand sa base était une image débruitée, nouvelle à chaque position de curseur ;
        elle ne l'est plus que si l'appelant dit que l'image est la même d'un rendu à l'autre
        (`RenderPipeline.apply(…, imageIsStable:)` : l'original décodé ou son proxy). Le canal
        sombre du Dehaze était mis en cache à la taille de l'image de travail alors qu'il suit
        la balance des blancs et l'exposition : il n'est plus gardé qu'à sa taille d'analyse
        (512 px), l'airlight est lu sur cette petite image, et la réduction tient les bords
        d'abord (clampedToExtent, échelle, recadrage). Mesuré sur 40 positions d'exposition
        avec Dehaze, contexte Metal comme celui du canevas, Debug : sur 24 Mpx, empreinte de
        1,2 à 5,8 Go avant contre 0,4 à 0,5 Go après, rendu médian de 31 à 6 ms (maximum de
        147 à 19 ms) ; sur 6 Mpx (taille du proxy), 0,2 à 2,1 Go avant contre 0,17 à 0,21 Go
        après, rendu de 6 à 3,4 ms. La netteté négative floutait sans tenir les bords et
        laissait un liseré semi-transparent ; elle passe par `clampedToExtent()` comme
        `LocalContrast`. Leçon : la règle « pas d'intermédiaire en cache pour une image par
        position de curseur » vaut pour tout ce qui suit un curseur en amont, pas seulement
        pour le débruitage ; un intermédiaire ne se met en cache qu'à petite taille ou sur
        une image stable. Des tests le vérifient en lisant les nœuds `intermediate-cached` de
        la description du graphe Core Image (pas une API : peut changer avec le système).
      - Photos : les lectures PhotoKit quittent l'acteur principal. `refetch()` et la
        première liste de `load()` listaient de façon synchrone sur l'acteur principal (100 à
        200 ms mesurés pour une recherche ou un lieu) : elles listent désormais hors de
        l'acteur principal, comme la recherche. Un `ListingGate` numérote chaque liste lancée
        et seule la dernière s'applique ; la recherche note ses correspondances avant de
        lister, pour qu'une liste relancée entre-temps (une suppression) les reprenne ; une
        suppression ou une restauration attend sa liste et ne liste qu'une fois. Les commandes
        sur la sélection (note, drapeau, rotation, lieu, date, suppression) passent par
        `LibrarySource.unorderedAssets(withIDs:)` : pour Photos, une seule requête
        `fetchAssets(withLocalIdentifiers:)` pour tous les identifiants pas encore lus, au lieu
        d'une par photo. L'audit disait que le cache `materialized` ne se remplissait jamais :
        à moitié vrai, il se remplit par les vignettes, pas par les lignes de la grille (le
        commentaire disait l'inverse). Les requêtes de vignettes sont annulées avec la tâche
        de leur cellule. Rien de mesuré dans l'appli : relever « Refetched … off the main
        actor in » et « Looked up N photos, M fetched at once, in » (⌘A sur 5 000 photos).
        Reste à mesurer `PHFetchResult.index(of:)` par photo pour les exports dans l'ordre de
        la grille.
      - Annulation : dans l'éditeur, la note, le drapeau et les mots-clés passent par
        `MetadataEditing`, comme dans la grille ; leur annulation est enregistrée sur la
        source, après une écriture réussie, et survit au passage à la photo suivante (avant,
        `close()` l'effaçait avec le modèle). La barre de mots-clés suit l'annulation par le
        rappel `applied`. Le curseur d'accessibilité (VoiceOver, clavier) valide chaque pas,
        le système n'envoyant pas de fin d'édition pour ces pas, et `close()` valide le
        changement resté en attente, qui était perdu. Dans `UndoableSteps`, une annulation qui
        échoue ou que l'utilisateur refuse (suppression refusée dans l'alerte de Photos) ne
        laisse plus de Rétablir inerte : chaque action a sa propre cible, l'action vide est
        retirée et l'annulation d'origine réenregistrée. Un rétablissement qui échoue ne peut
        pas être remis (seule une annulation empile un Rétablir) : on retire seulement
        l'action vide. Leçon : `UndoManager` ne garde pas ses cibles, le gestionnaire d'action
        doit capturer la sienne (sinon plantage).
      - Travaux en arrière-plan de l'éditeur : un changement de redressement, de quart de
        tour ou de miroir annule la résolution des masques de modèle en cours, et une tâche
        annulée n'écrit plus rien (avant, des masques calculés sur l'ancien cadre restaient
        comme s'ils étaient à jour). Le collage de réglages et les rotations depuis la grille
        lisent chaque photo une seule fois ; une photo illisible est consignée et ignorée au
        lieu de faire échouer tout le lot, et seules les photos écrites entrent dans
        l'annulation. L'aperçu d'export transmet l'annulation de `.task(id:)` à ses rendus
        détachés et n'affiche son résultat que si la photo et le rendu demandés sont toujours
        les mêmes (`previewKey`).
      - Décisions des dossiers jamais perdues : les indexeurs réécrivaient des lignes entières
        lues avant leur travail, si bien qu'une note, un drapeau ou une retouche enregistrés
        entre-temps revenaient en arrière dans le catalogue, et `updateSidecar` pouvait effacer
        des en-têtes tout juste lus. Chaque écrivain ne met plus à jour que ses colonnes (le
        fichier pour le listage, l'en-tête pour la phase B, les décisions pour le sidecar ; un
        test vérifie que chaque colonne a un propriétaire). La phase B laisse de côté un
        en-tête lu avant un changement du fichier, le listage garde les décisions écrites
        depuis sa lecture du sidecar. Les écritures de sidecars d'un dossier passent l'une
        après l'autre (`SerialAccess`), pour que deux changements rapprochés ne s'écrasent
        plus (reproduit par un test), et ont quitté l'acteur principal avec la lecture de leur
        date.
      - Aperçus gardés à la notation : `PreviewCache` était indexé par la date du sidecar,
        que déplace chaque note, drapeau ou mot-clé, si bien que noter une photo retouchée
        relançait un rendu complet. La clé est désormais la photo, la date de l'original et
        une empreinte de la recette aux clés triées (`recipeDigest`, nouvelle colonne ;
        migration v11 qui fait relire les sidecars des photos retouchées). Un original
        remplacé invalide aussi son aperçu, ce qui n'était pas le cas. Un aperçu impossible à
        écrire ne fait plus échouer l'enregistrement (la recette est écrite, la grille refait
        l'aperçu) ; `CacheError` est devenu `LocalizedError`.
      - Écritures groupées (1/12/2026). Michaël, après avoir testé les corrections : « Pas
        hyper rapide de mettre la note sur 524 photos mais acceptable ». Les journaux de son
        essai : lecture de la sélection en 81 ms (la requête groupée du jour), mais 4,5 s pour
        noter 573 photos et 3,5 s pour l'annuler, une transaction `performChanges` par photo
        (6 à 8 ms chacune) et une notification de changement de Photos par transaction. Il
        demande de le corriger et « à voir si le même principe est à appliquer pour d'autres
        opérations appliquées à de nombreuses photos ». Les sources écrivent désormais une
        sélection en une fois (`LibrarySource.write(_:)`, `AssetChange` : note, drapeau,
        mots-clés, date, lieu) : Photos par transactions de 500 photos au plus, les mots-clés
        actuels lus tous ensemble hors de l'acteur principal ; un dossier écrit tous les
        sidecars hors de l'acteur principal puis les décisions en une transaction du catalogue
        (une par photo faisait relire le dossier entier par l'observation) ; la carte passe à
        chaque membre sa part. Les setters d'une photo passent par le même chemin, plus de code
        en double. Mesuré sur un dossier de 500 photos, Debug : 6,8 s avant, 0,2 s après, grille
        à jour en 0,9 s au lieu de 7,5 s. Dans Photos, mesuré par Michaël sur les mêmes 573
        photos (« c'est beaucoup plus rapide ») : 2 transactions, 403 ms pour noter au lieu de
        4,5 s, 237 ms pour annuler au lieu de 3,5 s. Opérations sur beaucoup de photos laissées telles quelles :
        la duplication Photos (une transaction par photo, rare sur une grande sélection),
        l'import depuis un appareil (la copie des fichiers domine), le collage de réglages et les
        rotations (le rendu de chaque photo domine), et la lecture des mots-clés actuels avant
        un changement de mots-clés, une requête par photo dans `MetadataEditing`, à mesurer.
      - Banc de mesure (1/12/2026), à la demande de Michaël : « Construis le banc de mesure
        des performances si tu penses que ça peut apporter des optimisations ». `Benchmarks/`
        (voir son README) : `Core` mesure les paquets sur des données générées, `Views` les vraies
        vues de l'appli hors écran, sans prendre le focus ; budgets (16 ms par cran de
        curseur), références en Debug et en Release, régressions signalées. Premiers résultats
        (Release, sauf mention) :
        - Hors budget : l'inspecteur de l'éditeur recalcule tout son `Form` à chaque cran
          (22 ms par position, un curseur seul 1,4 ms ; un glissement occupe le fil principal
          à 90 %) ; la fenêtre de bibliothèque coûte 57 ms à chaque mise à jour, même quand rien
          ne change (notifications de Photos pendant la synchronisation) ; ⌘A sur 74 000 photos
          150 ms. Identique en Debug : c'est la structure des vues.
        - L'observation du catalogue (`ValueObservation.tracking`) relit le dossier sur la file
          d'écriture et bloque chaque écriture : une note sur 5 000 photos 106 ms au lieu de
          0,1 ms, et la phase des métadonnées devient quadratique (7,3 s au lieu de 1,4 s sur
          5 000, 12,6 s en Debug). C'est le vrai quadratique, pas `itemsNeedingMetadata`
          (0,7 à 2 ms par lot) que l'audit soupçonnait.
        - En Debug seulement : le cube TSL se construit sur le fil principal à chaque cran du
          mélangeur (21 ms, 1,3 ms en Release) ; les boucles de `RetouchRenderer` hors cible -O
          (3,2 s contre 0,7 s pour un grand trait).
        - Moindres : une sauvegarde pendant un geste recalcule les remplissages (207 ms contre
          90) ; un nouveau scan sans changement coûte autant qu'un premier ; `ExifDate` crée un
          `DateFormatter` par lecture (2 s contre 0,5 s pour 10 000 dates) ; le cube du masque
          de couleur refait à chaque rendu (2 ms en Debug) ; un `CIContext` par encodage (7 ms).
        - Écartés par les chiffres : toutes les familles de réglages rendent en 1 à 9 ms par
          position, en 24 Mpx comme sur le proxy, sans mémoire qui grimpe ; la sélection de 50
          photos lue plusieurs fois, `OutgoingPhoto` en double, la fermeture d'un menu, le
          défilement de la grille, `itemsNeedingMetadata`, l'export.
      - Fenêtres du banc au premier plan (10/12/2026), Michaël : « C'est possible d'éviter le
        steal focus de fenêtre pendant tes tests de développement ? Quand tu travailles, je me
        retrouve très souvent avec des fenêtres en premier plan et je ne peux plus voir ce que je
        fais. Si c'est indispensable, c'est pas grave, tu peux continuer ;) » (déjà demandé le
        11/11 pour les sondes). Mesuré avec un observateur de la liste du serveur de fenêtres
        (`CGWindowListCopyWindowInfo`, toutes les 40 ms) : sur macOS 27.2, la fenêtre « hors
        écran » du banc ne l'était plus. À son affichage (`orderBack`), le système la ramenait sur
        l'écran principal, opaque, parmi ou devant les fenêtres des autres applis (rang 0 sur 3
        dans un essai isolé), sans prendre le clavier ; celle de la bibliothèque était en plus
        réduite à 1358 points de large pour 1440 comme pour 1800 demandés. 80 états visibles
        relevés sur quatre scénarios. Les scénarios ne mesuraient donc pas la fenêtre qu'ils
        décrivent (`editor-return` : 18 cellules par retour à 1358 de large, 30 à 1800).
        Corrigé dans `BenchWindow` : la fenêtre refuse la contrainte du système
        (`UnconstrainedWindow`), reprend sa place et sa taille après son affichage, et reste
        quasi transparente et traversée par les clics où qu'elle soit ; un message sur la sortie
        d'erreur si un système futur la déplace encore. Vérifié avec le même observateur sur
        `grid`, `window-zoom`, `editor-display`, `editor-open` et `editor-return` : aucun état
        visible, et l'appli au premier plan ne change jamais. Restent posés à l'écran, à 1 %
        d'opacité, les trois cas qui exigent les animations du système (repli de la barre
        latérale, zoom de la fenêtre, contrôle d'affichage de l'inspecteur). Les références
        enregistrées pendant que la fenêtre était réduite sont à refaire (lesquelles : inconnu).
        `open-app.sh --background` ouvre l'appli sans la mettre au premier plan, pour une
        vérification de l'agent (non essayé : l'appli de Michaël tournait). Noté au passage, non
        élucidé : les mesures de sélection de `grid-only` valent 9 à 14 ms ou 25 à 28 ms d'une
        passe à l'autre, sans lien avec la place de la fenêtre.
      - Gains rapides (1/12/2026), Michaël : « Et pourquoi pas appliquer quelques uns des
        autres gains que tu proposes, même s'ils ne sont pas majeurs, si ce sont des quick wins
        tu peux. » Boucles par couleur et par pixel optimisées en Debug aussi : le cube du
        mélangeur (33³) et celui des masques de couleur (17³) se construisent dans une petite
        cible `ColorGrid` compilée en `-O`, le cube du masque de couleur est mis en cache
        par plage, et les copies autour de `PatchFill` passent dans HealingFill (`FillPixels`).
        Debug : un cran du mélangeur de 21,4 à 1,3 ms, un rendu TSL de 27 à 3,5 ms, un curseur
        avec masque de couleur de 2,0 à 0,1 ms, une retouche de 707 à 141 ms (petite) et de
        3 347 à 726 ms (grande) ; Release inchangée. Ce qui reste d'une grande retouche
        (≈ 700 ms) est la recherche de `PatchFill` elle-même.
        `ColorGrid` gardait d'abord sa propre copie des formules d'EditModel ; à la demande de
        Michaël (« supprime la duplication de ColorGrid »), EditModel est désormais compilé en
        `-O` en Debug lui aussi (données et formules seulement) et `ColorGrid` appelle
        `HSL.Evaluator` et `ColorRange.weight` : même vitesse (cran du mélangeur 1,4 ms en
        Debug), plus de copie.
      - Dates EXIF lues par `Date.ParseStrategy` au lieu d'un `DateFormatter` par appel :
        10 000 dates de 2 186 à 45 ms (550 ms avec un formateur gardé par fuseau) ; plus
        stricte, un 30 février ou « 24:00:00 » ne sont plus reportés au lendemain. Un seul
        `CIContext` pour tous les encodages : JPEG de 2048 px de 16 à 3,6 ms, export 24 Mpx de
        173 à 74 ms. Fusionner les deux encodeurs, essayé puis abandonné : l'encodeur JPEG de
        Core Image est sept fois plus rapide qu'une CGImage passée par ImageIO (3,8 contre
        27 ms).
      - Fenêtre de la bibliothèque : chaque partie ne se met plus à jour que quand ce qu'elle
        montre change. Le corps de `LibraryContentView` ne lit plus ni la sélection ni ce qui
        change avec la liste ; sous-titre, bandeaux, panneau Info et boutons Mois, Partager et
        Rotation lisent ce qu'ils affichent dans de petites vues à eux, et les commandes de menu
        liées à la sélection sont publiées par un modificateur à part (`SelectionCommands`). Les
        photos à partager se font à la demande (`OutgoingPhotos`). Banc de vues, 74 000 photos,
        Release : une notification qui ne change rien de 62 à 27 ms (dont environ 20 ms propres
        au banc, mesurés par `grid/source-publish-only`), Échap sur une photo de 39 à 22 ms, le
        retour de ⌘A à une photo de 157 à 64 ms ; Debug : 73 → 38, 45 → 32, 250 → 60 ms. Reste
        ⌘A à 130 ms, dont environ 75 ms pour `ShareLink`, qui parcourt tous ses éléments quand
        il est construit ; le seul remède serait un bouton Partager qui ouvre
        `NSSharingServicePicker` et ne fait les éléments qu'au clic, c'est-à-dire contourner le
        composant système. Tranché par Michaël le 2/12/2026 : « on va garder le ShareLink du
        système ». Le Partager du menu Fichier est aussi un `ShareLink` sur la sélection.
      - L'observation du catalogue ne bloque plus les écritures. `ValueObservation.tracking`
        relisait le dossier sur la file de l'écrivain : à 5 000 photos, chaque écriture
        attendait une relecture complète (60 à 120 ms), une note mettait 90 à 125 ms à
        s'écrire, et la phase des en-têtes, observée comme dans l'appli, prenait 7,7 s en
        Release et 14,7 s en Debug au lieu de 1,4 et 2,2 s. La requête d'un dossier lisant
        toujours les mêmes colonnes, `trackingConstantRegion` relit sur un lecteur du
        `DatabasePool` pendant que l'écriture suivante passe ; `removeDuplicates` écarte les
        listages identiques et `bufferingNewest(1)` ne donne que le dernier. La note s'écrit en
        1 ms, la phase observée tombe à 1,1 s en Release et 1,9 s en Debug. Le `apply` de
        `FolderLibrarySource` (11 ms en Release, 30 à 90 ms en Debug à 5 000) est préparé hors
        de l'acteur principal (`FolderDelivery`) : plus de blocage de plus de 16 ms pendant une
        rafale de 100 lots, contre 20 en Debug avant (1,2 s au total). Reste la relecture
        elle-même, 64 ms en Release et 117 ms en Debug pour 5 000 lignes, qui fait la latence
        d'affichage d'une note (80 ms en Release) ; piste : décoder `CatalogItem` sans Codable,
        ou ne relire que les lignes écrites.
      - Inspecteur des réglages découpé en cartes (`CardReader`, `Qaama/Editor/InspectorCard.swift`) :
        l'observation suit `recipe` en entier, donc chaque carte lit sa part du modèle dans un
        petit lecteur et la reçoit en valeurs simples ; la carte et ses curseurs (`CardSlider`)
        sont `Equatable`, et une position de curseur ne refait plus que les lecteurs et la carte
        touchée, l'arrivée de l'histogramme seulement l'histogramme. Piège : `.equatable()`
        autour d'une vue dont le corps est une `Section` fait perdre au `Form` ses sections ; on
        laisse SwiftUI appeler `==` de lui-même. Ancienne et nouvelle version lancées l'une
        après l'autre (Release, machine environ deux fois plus lente qu'au moment de la
        référence) : cran de l'inspecteur 51,8 → 35,1 ms, arrivée de l'histogramme 44,1 →
        16,9 ms, glissé à 60 Hz 14,6 → 8,9 ms par tour, éditeur entier en glissé 30,8 → 12,5 ms
        (p95 141 → 15 ms). Le cran isolé reste au-dessus du budget de 16 ms : il reste une
        quinzaine de lecteurs refaits à chaque position et le calcul des différences du `Form` ;
        piste suivante, une observation plus fine dans EditorKit (valeurs par carte rangées dans
        `recipe.didSet`). Nouveau scénario `editor-display` : après chaque changement (curseurs,
        interrupteurs, annuler, calque, autre photo), l'inspecteur qui l'a vécu doit dessiner au
        pixel près ce que dessine un inspecteur neuf ; il a détecté une carte volontairement
        rendue périmée, et les 18 états sont identiques à l'ancien inspecteur.
      - Inspecteur, observation plus fine (2/12/2026), à la demande de Michaël : « Fais
        l'observation plus fine dans EditorKit pour l'inspecteur ». Mesure faite,
        l'observation par carte seule ne changeait rien : dès qu'une carte du `Form` est
        réévaluée, même à l'identique, SwiftUI remet en page tout le `Form`, qui n'est pas
        paresseux, jusqu'à trois fois par cran (65 % du fil principal au profileur). EditorKit
        tient donc `EditorModel.inspector` (`InspectorState`), mis à jour dans `recipe.didSet`
        et `selectedLayerID.didSet` en n'assignant que ce qui a changé : ce que les cartes
        mettent en page (interrupteurs, masques, cible), qui ne change qu'au clic, et les
        valeurs des curseurs, lues seulement par le nombre (dessiné par-dessus une copie cachée
        de la valeur la plus large) et par le pouce (déplacé par un décalage) ; un cran
        redessine deux petites vues et ne remet rien en page. Idem pour l'histogramme (cadre de
        hauteur fixe). Le profil de l'éditeur entier a aussi trouvé l'aperçu du glisser-déposer
        du canevas, qui calculait une image de la photo sur le fil principal à chaque cran, et
        le zoom et les surcouches reconstruits à chaque image (`CanvasRenderer.imageExtent`
        n'est plus assignée que si elle change). Binaires ancien et nouveau en alternance,
        machine 3 à 4 fois plus lente que la référence, Release : `inspector.tick` 31 → 8-13 ms
        (p95 33-37 → 13-17 ms), éditeur entier 46 → 12-14 ms ; ramené à la vitesse de
        référence, un cran coûte 3 à 5 ms, sous le budget. Le `didSet` coûte 5 à 10 µs de plus
        par cran. Les 18 états d'`editor-display` sont identiques à l'octet à l'ancien
        inspecteur. Leçon : dans un `Form` long, ce qui bouge pendant un geste vit dans une
        feuille qui ne participe pas à la mise en page (surcouche, décalage), lue par
        observation, jamais passée en valeur à la carte.
- [ ] Ouverture et fermeture animées des photos depuis la mosaïque (demande de Michaël le
      01/12/2026 : « ça permettrait d'avoir la sensation d'une UI plus fluide, car c'est une
      étape un peu lente. Pendant le chargement de l'image en grand, ça pourrait être une
      version un peu floutée »).
      - Arbitrage : garder la grille en vie sous l'éditeur pour animer le retour a été écarté
        (Michaël : « me fait un peu peur en terme d'usage mémoire / performance »). Peu de
        mémoire en jeu (la grille ne tient que les vignettes à l'écran), mais une grille
        masquée travaillerait pendant l'édition : notifications de Photos, vignette de la photo
        rendue à nouveau à chaque enregistrement, mise en page à chaque largeur. La fermeture
        animera donc vers la grille reconstruite, une fois la cellule placée. Photo hors écran
        au retour : « à voir ce que ça donne à l'usage ».
      - [x] Ouverture (01/12/2026). Les cellules disent à `GridOpenings` la vignette qu'elles
        montrent et le cadre de leur photo dans la fenêtre (lu avec le cadre qu'elles
        donnaient déjà, donc sans appel de plus en défilant) ; à l'ouverture,
        `PhotoOpeningOverlay` fait grandir cette vignette de sa cellule jusqu'à la place de la
        photo ajustée, sur fond noir, s'y floute légèrement, et s'efface dans le canevas quand
        la session signale la première image dessinée (`EditorSession.drawnAssetID`, posé
        aussi si la photo n'a pas pu s'ouvrir). Après 1 s sans photo, l'indicateur
        « Opening original… » s'y ajoute. Benchmark des vues `grid`, ancienne et nouvelle
        version en alternance sur machine chargée : écarts dans le bruit, défilement 2,8/3,0 ms
        avant, 2,7/1,8 ms après. Non vérifié à l'écran par moi : rendu, durée (0,32 s), flou
        (6 pt) et concordance des coordonnées (journal « Opening … from … in a canvas at … »)
        à juger par Michaël.
        Premier essai de Michaël le 02/12/2026 : « la photo "sort" du coin en bas à droite et
        non de la vignette double cliquée ». Journal : le vol partait dans une mise en page
        provisoire de la fenêtre (canevas de 500 × 100 à x = -200), qui changeait en plein vol.
        Leçon : n'animer qu'une progression (`OpeningFlight`, `Animatable`) et recalculer départ
        et arrivée à chaque image depuis le cadre du moment.
        Deuxième essai (02/12/2026, vidéo de Michaël) : « ça part du bon endroit », mais « ça
        saccade pas mal », « un petit clignotement noir au moment où la photo se charge ».
        Vidéo image par image et journal : le vol a pris 0,48 s au lieu de 0,32, retenu par le
        premier dessin du canevas sur l'acteur principal (72 ms, Core Image prépare ses
        filtres) ; l'inspecteur (environ 150 ms) se construisait pendant le fondu ; et la
        première image comptée comme affichée avait été dessinée dans la mise en page
        provisoire, effacée par le changement de taille : le fondu découvrait du noir pendant
        plus de 200 ms. Corrigé : `CanvasRenderer.presentedImage` ne vaut que pour la taille
        actuelle de la vue (remis à nil quand elle change) ; pendant le vol le canevas ne
        dessine pas (`holdsDrawing`, via `EditorSession.holdsCanvas`) et la session ne
        s'installe sur la photo qu'une fois la vignette partie (`holdsSettling`). Le journal
        donne aussi le délai entre le double-clic et le départ du vol (190 ms sans image sur
        la vidéo, à mesurer).
        Troisième essai (02/12/2026) : « c'est beaucoup mieux ». Journal : le vol part 48 à
        87 ms après le double-clic ; la photo arrive 40 à 50 ms après l'atterrissage. Mais
        l'atterrissage tombait 480 à 530 ms après le départ au lieu de 320, y compris quand la
        photo mettait 1,9 s à s'ouvrir (rien d'autre ne tournait) : c'était la fin du ressort
        (`.smooth`), pas une saccade. Remplacé par une courbe de 0,32 s, dont la fin tombe avec
        celle du mouvement.
        Quatrième essai (02/12/2026) : « c'est assez fluide, on passe à la fermeture ».
      - [x] Fermeture (02/12/2026), à essayer. Au retour, `PhotoLanding.begin` prend une image
        du canevas à sa taille à l'écran (2048 px au plus ; la photo entière ajustée si elle
        était zoomée) ; la grille, refaite, la dessine dans son contenu (comme le rectangle de
        sélection : un overlay autour de la vue défilante lui ferait perdre le bord doux sous
        la barre d'outils), à sa place dans la fenêtre, sur le noir du canevas. Dès que la
        cellule de la photo s'est placée, la photo s'y rétracte (0,3 s, courbe) pendant que le
        noir s'efface ; la cellule reste masquée jusque-là, puis jusqu'à ce qu'elle ait sa
        vignette (0,4 s au plus). Pas de cellule après 0,6 s (photo hors du listage) : la photo
        s'efface sur place. Comme à l'aller, seule la progression est animée, et le point de
        départ suit le défilement de la grille vers la photo. Benchmark des vues `grid`, trois
        passes en alternance avec l'ancienne version : écarts dans le bruit. Journal : « Took
        the canvas … in … ms », « Landing … after closing ».
        Retour de Michaël le 02/12/2026 : « La fermeture marche bien », et pour les deux sens
        « je ferai l'animation un petit peu plus rapide. Afin que l'application donne
        l'impression d'être assez "snap" ». Journal : image du canevas en 5 à 7 ms, vol du
        retour lancé 100 à 120 ms après le clic (la grille refaite). Durées passées à 0,24 s
        (ouverture) et 0,22 s (fermeture), fondus à 0,12 s. Constat au passage : malgré la
        courbe, l'ouverture note toujours l'atterrissage 480 à 510 ms après le départ ; ce
        n'était donc pas le ressort, mais vraisemblablement la première image de l'éditeur,
        lourde à construire (les 190 ms sans image de la première vidéo), qui retient le
        début du vol. À mesurer : c'est là que reste le gain pour l'impression de vivacité.
      - Mesure de l'échange grille ↔ éditeur (02/12/2026, demandée par Michaël). Nouveau
        scénario `editor-open` du benchmark des vues : la vraie fenêtre de bibliothèque
        (74 000 photos), l'éditeur ouvert par le chemin du retour arrière
        (`LibraryPlace.editedAssetID`), Échap pour revenir ; puis chaque moitié seule dans une
        fenêtre à part. Debug, médianes de 5 passes, identiques avant et après les animations :
        ouverture 219 ms d'un seul tour (éditeur seul 111 ms, grille qui s'en va 27 ms) ;
        fermeture 394 ms d'un seul tour (grille seule 40 ms, éditeur qui s'en va 64 ms).
        Time Profiler sur le même scénario : la barre d'outils, entièrement refaite à chaque
        échange (`ToolbarBridge.makeStorage`, `NSToolbarView layout`), prend environ 60 % du
        tour d'ouverture et 30 % de celui de fermeture ; à la fermeture s'y ajoutent la mise en
        page de la grille, ses cellules et le formulaire Info. Le tour suivant l'ouverture
        (environ 150 à 180 ms) est l'inspecteur des réglages construit à l'installation sur la
        photo, déjà repoussé après le fondu. Ces tours tiennent toute animation SwiftUI, menée
        par le fil principal : le vol ne part qu'après l'échange. Au passage : fermer une
        fenêtre de bibliothèque où l'éditeur a été ouvert fait planter la sonde (vérification
        d'exécuteur dans `LibraryContentView.browser`), avant ces changements comme après ; non
        vérifié dans l'app.
      - Décisions de Michaël le 02/12/2026 : « Core Animation pour le vol », et pour le panneau
        de droite « garder le dernier onglet ». Sa demande : que le panneau Info « reste affiché
        en permanence avec les infos plutôt que d'afficher les infos avant le double clic, ne
        rien afficher pendant l'ouverture de l'image, puis le réafficher », sans recalculer
        l'histogramme.
      - [x] Vol en Core Animation (02/12/2026), à essayer. `PhotoFlightOverlay` dessine la photo
        dans une fenêtre enfant transparente posée sur la fenêtre (ni clic ni focus) ; le vol est
        validé (`CATransaction.flush`) avant l'échange des vues, et c'est le serveur de rendu qui
        le fait avancer pendant que le fil principal est tenu. Destination donnée dès le départ
        quand elle est connue (le dernier cadre du canevas à l'ouverture, la cellule d'origine
        au retour sur la même photo), puis corrigée à chaque nouvelle mise en page : animations
        additives, la photo s'infléchit au lieu de sauter. Le flou d'arrivée est une copie
        floutée de la vignette (bords tenus) vers laquelle le contenu fond pendant le vol. Le
        retenue du premier dessin du canevas (`holdsDrawing`) n'a plus de raison d'être et est
        retirée ; l'installation reste retenue jusqu'au fondu. Les vues SwiftUI du vol
        (`PhotoOpeningOverlay`, `PhotoLandingView`) disparaissent.
      - [x] Panneau de droite (02/12/2026). L'éditeur retenait déjà le dernier onglet choisi
        (`restingTab`) mais démarrait un instant sur Réglages : il part maintenant directement
        de cet onglet. L'onglet Info s'affiche dès l'ouverture, sans attendre l'installation
        (seuls Réglages, Recadrage et Retouche, lourds, l'attendent). L'histogramme du panneau
        Info de la grille (`AssetInfoModel`, remonté dans `LibraryContentView`) est passé à
        l'éditeur (`EditorModel.seedHistogram`) : pas de rendu de l'histogramme pendant
        l'ouverture, celui du réglage le remplace à l'installation ou au premier changement.
      - Retour de Michaël le 02/12/2026 : « C'est fluide », et « pourquoi les histogrammes
        changent d'échelle d'une vue à l'autre ? » (captures : même photo, grille et éditeur).
        Journal, même photo : vignette 288 × 512 8 bits sRGB contre rendu 1080 × 1920 réduit à
        512, formes presque identiques (pics R 91/99, G 84/79, part des tons sombres à 2 % près,
        ombres bouchées des deux côtés). Ma première piste (la vignette 8 bits qui écraserait
        les bleus sombres) était fausse. Cause : l'échelle se calait sur la plus haute case
        hors des deux extrêmes, ici un pic étroit de bleus presque noirs dont la hauteur bouge
        avec la moindre différence de réduction. Corrigé à sa demande (« vas-y pour l'échelle
        lissée ») : `HistogramComputer.top(of:)` prend le plus haut des canaux moyennés sur
        5 cases, sans les 4 cases de chaque bout ; ce qui dépasse est plafonné, les triangles
        disent l'écrêtage. Vaut pour tous les histogrammes (grille, Info, Réglages). Au passage,
        l'arrivée du vol n'est plus repoussée par une mise en page provisoire qui revient à la
        destination prévue (ouverture terminée à 384 ms au lieu d'environ 550), et le test
        `theProxyIsShownUntilTheScreenOrTheRecipeAsksForThePhotosOwnPixels` attend le décodage
        au lieu de 30 ms (il échouait après chaque recompilation).
        Toujours un écart après l'échelle lissée (Michaël : « Je vois toujours des différences
        d'échelle »). Valeurs brutes au journal : les tons moyens différaient parce que
        l'éditeur réduisait son rendu par une simple transformation, qui garde le bruit et étale
        les tons ; `HistogramComputer` réduit désormais par Lanczos (bords tenus), et les plus
        hautes cases des tons moyens concordent (vert 0,0102 contre 0,0101). Reste une échelle
        de 0,0127 (grille) contre 0,0153 (éditeur), fixée par les ombres de cette photo sombre,
        où la vignette de Photos et le rendu de l'original diffèrent vraiment. Options
        proposées : accepter, caler l'échelle sur les tons centraux, échelle absolue. Décision
        de Michaël : « On garde l'option 1 » (accepter l'écart) ; journal de diagnostic retiré.
      - [ ] **Plantage au retour de l'éditeur et retour saccadé** (signalés par Michaël le
        10/12/2026 : « l'appli est not responding […] après avoir ouvert une photo puis avoir
        cliqué sur le bouton de retour à la galerie (j'en avais fait plusieurs avant) », et dans
        tous les cas « on voit l'animation de la photo qui devient petite sur un fond tout noir
        […] puis d'un coup toute la mosaïque apparaît. Ça manque beaucoup de fluidité »).
        - Rapport (`Qaama-2026-12-10-095739.ips`) : précondition d'AttributeGraph
          (`AG::data::table::grow_region`) dans une mise en page ordinaire de la fenêtre
          (`LazySubviewPlacements.placeSubviews` → `LazyStack.place` → `StackPlacement.place` →
          `ForEachState.item`) : la `LazyVGrid` de la mosaïque construit ses cellules une à une,
          section après section, sans s'arrêter. Journal : dernier message du fil principal à
          09:57:04,02, 70 ms après la fin du tour de l'échange, puis 30 s dans cette seule mise
          en page jusqu'à l'arrêt. Troisième cas de la même famille (le 02/12 en retournant
          l'ordre, la sonde bloquée par un `.id` sur la grille), par un autre chemin : une mise
          en page, pas une demande de défilement.
        - Contexte de la session : ordre « les plus anciennes d'abord », grille à la rangée
          73 906 sur 74 300 (fin de la photothèque), fenêtre 1800 × 1052, vignettes de 207 pt ;
          trois photos supprimées dans la grille juste avant, puis une photo ouverte par
          double-clic (original dans iCloud, téléchargé en 2,4 s, voisines lues d'avance) et
          refermée 5 s plus tard. Aucun changement de la liste ni des mois pendant le retour.
        - Retour saccadé, mesuré au journal de la même matinée : la cellule de la photo est en
          place 1 097 à 2 052 ms après la fermeture (5 retours), contre 480 à 580 ms dans le
          benchmark des vues à la même rangée. Le vol (0,24 s) part avant l'échange et finit sur
          le noir du canevas ; la grille, refaite, n'apparaît qu'à la fin du tour. L'animation
          avait été réglée le 02/12 sur un tour de 200 à 400 ms.
        - **Non reproduit** hors de l'app malgré : rangée 300, 40 000 et 73 900 ; ordre
          croissant ; fenêtre et vignettes de la session ; trois suppressions avec les mois en
          retard de 1,5 s ; mois de tailles très inégales (1 à 1 600 photos) ; vol de retour
          actif ; fenêtre à l'écran ; notification de Photos 0 à 700 ms après la fermeture. La
          grille fait à chaque fois 330 à 420 cellules et le tour dure 0,5 s. Ce que la sonde
          n'a pas : PhotoKit (coût des lignes, vignettes qui arrivent une à une), la fenêtre
          active (le focus donné à la grille au retour) et la souris.
        - Trouvé au passage, non traité : une fenêtre dont la largeur change (8 pas de 40 pt)
          dans la seconde qui suit le retour laisse la grille ailleurs (avril 2025 ou octobre
          2024 au lieu d'octobre 2026), avec des mois inégaux.
        - Ce que montre le nouveau journal dans la sonde : au retour la grille refaite est mise
          en page à 100 × 100 (une colonne), puis 638 de large (deux colonnes), puis à sa vraie
          largeur, et se replace par identifiant à chaque taille ; elle fait 347 cellules pour
          une trentaine à l'écran, des rangées 0 (le haut de la photothèque, construit avant le
          premier défilement) à 73 618.
        - Fait le 10/12/2026 : instrumentation, pour que la prochaine occurrence et chaque retour
          lent se lisent au journal. `GridBuildMeter` compte les cellules demandées à la grille
          par tour du fil principal et le temps de lecture de leurs lignes : une ligne au-delà
          de 600 cellules, et une erreur **pendant** la mise en page à 3 000 cellules puis à
          chaque doublement (« A grid is walking »), avec le dernier endroit où la grille s'est
          envoyée. `AssetGridView` dit chaque arrivée (« Going to row … of …, n columns in
          L×H »), `GridWidthSettler` la largeur prise, `LibraryContentView` le tour de la
          fermeture (« Back in the grid … ms after closing », cellules faites, rangées, temps de
          lecture). Scénario `editor-return` du benchmark des vues : la configuration de la
          session, mois inégaux et suppressions compris (`ScaleLibrarySource.unevenMonths`,
          `remove(listedRow:)`), avec un budget en cellules par retour (6 000 ; 347 mesurées).
        - Journal de l'app après instrumentation (10/12/2026, sept retours de Michaël, rangée
          72 290 sur 74 283, 5 colonnes dans 1300 × 1000) : « Back in the grid » 1 337 à 1 796 ms
          après la fermeture, 394 à 605 cellules faites des rangées 0 à 72 311, dont **658 à
          1 052 ms à lire leurs lignes dans PhotoKit** (environ 1,5 ms par ligne) ; la grille
          reste 0,8 s dans sa première taille provisoire (100 × 100, une colonne). Le benchmark,
          où une ligne ne coûte rien, ne pouvait pas le voir. Aucune marche de la grille.
        - Vu par Michaël le même jour : « l'image devient de plus en plus petite par dessus
          l'image ouverte en grand. Une fois que l'image animée a atteint sa taille miniature, la
          grille s'affiche d'un coup ». Cause : le noir du canevas s'effaçait avec le vol, sur un
          éditeur encore affiché tant que le fil principal était tenu.
        - Décisions de Michaël le 10/12/2026, chiffres en main : **garder la grille en vie sous
          l'éditeur** (il revient sur son arbitrage du 01/12), et pas de garde-fou contre une
          grille qui construit tout (« Pas maintenant » : le journal dira la cause, et la grille
          gardée supprime le chemin où c'est arrivé).
        - [x] Grille gardée sous l'éditeur (10/12/2026), à essayer. `LibraryContentView` n'a plus
          qu'un contenu : la grille (ou la carte), le canevas de l'éditeur en surcouche, un seul
          inspecteur et une seule barre d'outils dont le contenu change. `EditorView` est scindé
          en `EditorPane` (canevas, touches, commandes), `EditorInspectorPane` et `EditorToolbar`,
          qui partagent `EditorPanelState` ; il les assemble encore pour un éditeur montré seul.
          Le champ de recherche est posé sur une vue à part, absente pendant l'édition (vérifié à
          la sonde : 15 éléments de barre d'outils dont la recherche à côté de la grille, 12 sans
          elle dans l'éditeur, les colonnes de la fenêtre et le décalage de la grille inchangés
          d'un état à l'autre). La grille couverte ne prend ni touche, ni clic, ni focus, ne
          publie rien pour la barre des menus et ne se met plus à jour à chaque menu ouvert
          (`AssetGridView.isCovered`) ; elle garde sa taille tant qu'elle est couverte
          (`SettledWidth.isHeld`). Au retour, la photo vole vers sa cellule, connue d'avance
          (`GridOpenings`) ; le noir du canevas restait d'abord jusqu'à ce que l'éditeur soit
          parti (remplacé le jour même, voir plus bas). Si l'éditeur a avancé jusqu'à
          une photo hors de l'écran, la grille y va, comme avant.
          Benchmark des vues, Debug, scénario `editor-return` : 18 cellules refaites par retour
          au lieu de 347, tour de 310 à 330 ms au lieu de 485 à 526 ; `editor-open` : ouverture
          193 ms au lieu de 231. Coût pour l'édition, celui que Michaël craignait : une
          notification de Photos pendant qu'une photo est ouverte tient le fil principal 184 ms
          au lieu de 154 dans la sonde (dont l'essentiel est la sonde elle-même, qui relit ses
          74 000 dates), soit 30 ms de plus en Debug pour la grille masquée. Non mesuré dans
          l'app : le retour réel, la mémoire.
        - **Régression de mon fait, vue par Michaël au premier essai** (10/12/2026 : « Tout est
          horriblement lent […] j'ai carrément la roue qui tourne […] Puis même un plantage »).
          Journal : « A grid is walking », 38 000 cellules et 10 à 21 s à chaque photo ouverte
          ou refermée, puis l'arrêt (même pile que le matin). Cause : une ligne ajoutée après les
          mesures, « par précaution », qui retirait à la grille couverte son action de dépôt de
          fichiers. `GridFileDrop` pose `onDrop` ou non selon que l'action existe : la retirer
          puis la remettre change la nature du contenu de la grille, donc en fait une autre
          grille, que SwiftUI reconstruit entière en cherchant la rangée tenue par
          `ScrollPosition` (la leçon du `.id`, par un paramètre). Le benchmark ne le voyait pas :
          sa source n'acceptait pas de fichiers, l'action y était toujours absente. Corrigé : la
          grille couverte refuse le dépôt sans que l'action disparaisse ; `ScaleLibrarySource` a
          désormais les capacités de la photothèque (`.adding`, `.favorite`), et `editor-return`
          s'arrête comme l'app avec la ligne fautive, passe sans (30 cellules, 0,3 s).
          Leçons : **un paramètre optionnel qui alimente un modificateur conditionnel est une
          identité** ; ne rien ajouter après la dernière mesure ; la source de la sonde doit
          pouvoir ce que peut la photothèque.
        - Essai de Michaël après correction (10/12/2026) : « La fluidité est très bonne », et
          « il faudrait afficher la mosaïque dès le début de l'animation au retour d'une photo
          vers la mosaïque. À l'heure actuelle, elle apparaît une fois l'animation terminée ».
          Journal de ses dix retours : 440 à 477 ms au lieu de 1,3 à 1,8 s, 18 cellules, aucune
          lecture de PhotoKit ; mais le vol dure 0,24 s, et le noir du canevas restait jusqu'au
          départ de l'éditeur.
        - [x] Mosaïque visible dès le départ du vol (10/12/2026), à essayer. La fermeture se fait
          en deux tours du fil principal. Le premier, court, pose l'image du canevas par-dessus,
          masque le canevas (`PhotoLanding.hidesCanvas`, lu par la seule vue `LeavingCanvas`),
          masque la cellule et lance le vol : tout s'affiche ensemble, sans noir, la grille étant
          dessous. Le second retire l'éditeur (barre d'outils, colonne) pendant que le serveur de
          rendu fait voler la photo. Sonde, avec une fenêtre prêtée le temps de l'essai : grille
          montrée 26 à 45 ms après la fermeture, éditeur parti à 330-370 ms.
          `PhotoFlightOverlay.uncover()` n'a plus de raison d'être et est retiré.
        - [x] **Grille invisible sous l'éditeur** (23/12/2026), à essayer. Vu par Michaël : « quand
          une photo est ouverte, on voit la grille dans la partie floutée de la toolbar. La grille
          devrait être gardée en mémoire mais pas affichée du tout je pense (et réaffichée le plus
          rapidement possible lorsqu'on ferme la photo, juste avant que l'animation commence) ».
          Le canevas s'arrête sous la barre d'outils, la grille passait dessous. Son contenu est
          désormais transparent tant qu'elle est couverte (`HiddenUnderEditor`, toujours posé,
          dans la vue défilante), et se remontre dans le premier tour de la fermeture, avec le
          départ du vol. Sonde : plus de vignettes sous la barre avec une photo ouverte, grille
          montrée 23 ms après la fermeture, au même décalage.
        - [x] **Retour pendant « Opening original… »** (23/12/2026), à essayer. Vu par Michaël :
          « si pendant le "Opening photo", je décide de finalement revenir en arrière […] la photo
          reste en "Opening photo" pour toujours ». La vignette adoucie est dans la fenêtre du vol,
          au-dessus de la fenêtre. Le canevas n'ayant rien à montrer, `PhotoLanding.begin`
          renonçait, et la tâche qui devait retirer le vol (`PhotoOpeningHandoff.run`) était annulée
          avec l'éditeur : plus personne ne le retirait. Désormais la vignette repart vers sa
          cellule, et la tâche annulée retire le vol s'il est encore le sien (`FlightID`). Scénario
          `editor-leave-early` du benchmark des vues, qui échoue sans la correction.
          La lenteur, elle, venait d'iCloud : original absent du disque, reçu 21 s après la
          première demande. Cette demande n'était jamais annulée ; photo rouverte entre-temps, la
          première pouvait libérer ce que la seconde tenait pour enregistrer. Quitter une photo
          annule maintenant sa lecture (`EditorSession.release`), et ce qui arrive ensuite est ignoré.
          Le téléchargement, lui, continue : question de Michaël (« Tu es sûr en tout cas que ça ne
          continue pas de télécharger la photo en fond […] ? »), et le journal de Photos après
          son essai le montre. `cancelContentEditingInputRequest` n'arrête rien : deux photos
          quittées en cours de route ont fini d'arriver 6 à 7 s plus tard. Elles s'ouvrent alors
          tout de suite. Piste non essayée pour l'arrêter vraiment : demander l'original par
          `PHAssetResourceManager`, dont la requête a son annulation (`cancelDataRequest`).
          Laissé ainsi par Michaël le 23/12/2026 (« On laisse comme ça »).
        - Essai de Michaël (10/12/2026) : « C'est ultra fluide, au niveau de la sensation pour
          l'utilisateur c'est top », et « quand on quitte et revient sur l'app, il y a un décalage
          par rapport à là où on était sur la mosaïque ». Journal de ses cinq lancements de
          suite : la grille va à la rangée gardée (61 267, puis 60 496, 59 601, 58 801, 57 904),
          environ 800 rangées plus haut à chaque fois.
        - [x] **Place gardée au lancement** (10/12/2026), à essayer. Cause : la grille se place
          0,35 s après la liste, quand la photothèque n'a encore publié que les mois des 1 000
          premières rangées ; les autres arrivent 1,1 s plus tard, les noms de 238 mois
          s'insèrent au-dessus et le même décalage montre d'autres photos. Ce code n'avait pas
          changé ce jour-là. Corrigé : une grille ouverte sans ses mois retient sa place
          (`GridViewport.arrive(at:monthsArePending:)`) et y retourne quand ils sont lus
          (`alignWithMonths`), sauf si l'utilisateur a fait défiler ou si une flèche ou le choix
          d'un mois l'a emmenée ailleurs. Scénario `arrival` du benchmark des vues : il voyait la
          dérive aux trois places essayées (« 23–25 nov. 2024 » puis « 25 oct. 2024 »), il ne la
          voit plus.
        - [x] **Le plantage du matin, très probablement** (10/12/2026). En écrivant ce scénario :
          une grille à 394 rangées de la fin (la position de Michaël le matin) dont la source
          relit ses mois **pour la liste en place** s'arrête à tous les coups, avec la pile du
          matin. Les sections qu'elle montre sont remplacées par une seule de 73 000 rangées sans
          mois, et SwiftUI met en page toutes les rangées depuis la première pour retrouver sa
          place. À la fin exacte de la liste ou en son milieu, rien : 450 à 2 000 cellules. La
          photothèque le fait quand son index apprend quelque chose (`indexChanged`, qui
          relistait avec les mois provisoires), et une passe de l'indexeur se termine à
          09:57:04,07, à l'instant où le fil principal se fige ; mais le journal n'a pas la ligne
          « Refetched » qui devrait précéder, donc **non prouvé**.
          Corrigé des deux côtés : la photothèque garde ses mois quand elle relit la liste en
          place pour son index (`refetch(showingFirstRows: false)`), et la grille garde les mois
          qu'elle a tant que ceux qu'on lui donne sont provisoires pour la même requête
          (`GridViewport.months`). `arrival/relisted-near-the-end` : 200 à 300 cellules et 0,1 s,
          trois passes sur trois.
          Essais écartés, mesurés : renvoyer la grille à sa première vignette dans la mise à jour
          qui change les mois (tient quatre fois sur cinq) ; découper la section sans mois en
          pièces de 2 520 rangées (ne change rien à la marche, et l'ouverture de la grille prend
          6 à 10 s).
          Leçon : **ne jamais remplacer sous une grille en place ses sections par une seule,
          géante** ; ce qui est provisoire vaut pour une liste nouvelle, pas pour celle qu'on
          regarde.
        - Essai de Michaël (10/12/2026) : « la place est bien gardée au lancement ».
        - [x] **Toute nouvelle liste s'ouvre à son début** (10/12/2026, décidé par Michaël : « il
          vaut peut-être mieux faire le changement de comportement que tu proposes »). Un filtre,
          une recherche ou un tri changé laissait la grille à son décalage dans la nouvelle liste
          quand les plus récentes sont en haut : des photos que rien n'avait choisies, et près de
          la fin le risque de marche ci-dessus. La grille attend désormais la nouvelle liste pour
          toute requête qui change (`awaitListing`), et va à son début, ou à sa fin quand les plus
          récentes sont en bas (ce qu'elle faisait déjà dans ce cas). Quand les mois arrivent
          ensuite, elle reste sur sa première vignette, ou sur le bord haut au début d'une liste,
          sauf si l'utilisateur fait défiler. `arrival/new-query-far-down` : 103 cellules,
          grille au début. Vu au passage, non traité : une grille envoyée au bord haut se trouve
          12 pt plus bas que là où une bibliothèque s'ouvre.
          Essai de Michaël (10/12/2026) : « Je n'ai pas trop vu le souci, donc je pense que
          c'est bon ».
        - Vu par Michaël (10/12/2026), panneau de droite sur Info : « Je double clique sur une
          photo -> le panel clignote un peu, ce qui montre un rechargement. Pareil quand je fais
          "retour" […] Ce rechargement est-il nécessaire ? ». Non : deux panneaux se relaient
          dans la même colonne (`LibraryInspector` lu par `AssetInfoModel`, l'onglet Info lu par
          `EditorModel`), chacun relisant l'en-tête, les mots-clés et les albums ; l'onglet Info
          s'ouvrait vide et grisé. Journal : « Read the albums » à chaque ouverture et à chaque
          retour, « Details of … header read » au retour quand le double-clic avait interrompu
          la première lecture. Deux niveaux proposés ; Michaël : « commence par le premier ».
        - [x] Premier niveau (10/12/2026), à essayer. À l'ouverture, l'éditeur reçoit ce que le
          panneau de la mosaïque affiche déjà (`EditorModel.seedInfo` : nom, en-tête, mots-clés,
          comme l'histogramme) ; au retour, le panneau de la mosaïque reprend ce que l'éditeur
          montrait (`AssetInfoModel.adopt`), puis relit la photo sans rien effacer. Les albums
          sont lus dans un modèle de la fenêtre, que les deux panneaux partagent
          (`assetAlbumsModel`). L'onglet Info n'est plus désactivé pendant l'ouverture ; des
          mots-clés changés avant la fin de l'ouverture ne sont pas écrasés par ceux lus avant.
          Les deux formulaires sont toujours échangés : la carte du lieu, notamment, est
          refaite. Second niveau (un seul panneau) à décider après essai.
          Essai de Michaël (10/12/2026) : « C'est très bien, je vois juste un refresh de la carte
          (un petit clignotement) qui n'est pas gênant en soi ». Second niveau laissé de côté.
        - [x] **Une marche trouvée et corrigée grâce au journal** (10/12/2026), dans le scénario
          `order` du benchmark, qui s'arrêtait une fois sur cinq environ (signal 6, comme le
          plantage), avant comme après la grille gardée : ce n'est pas le retour de l'éditeur.
          Journal de `GridBuildMeter` : la grille avance de la rangée 0 vers la fin, quatre
          rangées à la fois, chacune construite deux fois (« rows 1476 … 1483 1480 … 1487 »),
          48 000 cellules en 13 s puis l'arrêt. Géométrie du défilement juste avant : la fenêtre
          vient de s'ouvrir, la hauteur estimée du contenu bouge encore (1 144 272, 1 140 848,
          1 139 850 pt pour un contenu de 3,5 millions) ; l'ordre est retourné, et la grille prend
          ce changement de hauteur pour l'arrivée de la nouvelle liste : elle vise la dernière
          rangée de l'ancienne (238 mois, liste pas encore republiée). Quand la nouvelle arrive,
          ce mois est en haut sans cette rangée : le cas mortel du 02/12, par une deuxième porte.
          Corrigé : la grille n'ouvre la liste attendue que lorsque la source dit avoir fini
          d'appliquer la requête (`LibrarySource.isApplyingQuery`, suivi par un `onChange`), et
          plus sur la seule hauteur ; `ScaleLibrarySource` le dit comme la photothèque.
          Leçon : **la hauteur du contenu d'une grille paresseuse change toute seule** pendant
          une seconde après une ouverture ou un changement de largeur ; ce n'est le signe de
          rien.
        - Reste : ce qui tient encore le tour du retour (barre d'outils refaite, inspecteur Info,
          départ de l'éditeur) ; geler la grille couverte si ses 30 ms par notification gênent
          les curseurs ; la largeur changée dans la seconde qui suit une arrivée.

- [ ] **Ranger après coup les photos des dossiers** (réflexion du 3/12/2026, rien de démarré).
      Point de départ : une question d'un utilisateur de Photomator lue par Michaël. Il avait
      ouvert une quarantaine de fichiers un par un, les avait retouchés, puis voulait « pack
      those images up into an album/collection/folder » sans trouver comment (« I'm aware that if
      I had uploaded a folder in the first place the images would be contained in that folder
      […] But do I have a choice? »). Vérifié par Michaël dans Photomator : on peut y ajouter
      des fichiers du disque un par un, qui apparaissent dans « All files » et dans un dossier
      virtuel « Imports » de la barre latérale ; les albums n'y existent que pour Photos. Le
      besoin est donc un regroupement après coup, indépendant de l'emplacement des fichiers.
      Dans Qaama aujourd'hui : albums de Photos (Add to Album › New Album… depuis la sélection) ;
      pour les dossiers, seulement un mot-clé (son entrée de la barre latérale montre ces photos,
      tous dossiers confondus) ou un filtre enregistré, limité à une bibliothèque ; rien pour
      déplacer des photos ou créer un sous-dossier depuis l'appli.
      Michaël retient trois fonctions (« 2 fonctions qui peuvent être utiles ») :
      - [x] **New Folder with Selection** (la piste 1 proposée) et **déplacement des photos** par
            glisser-déposer sur un dossier de la barre latérale, faits le 3/12/2026 à la demande
            de Michaël (« on peut commencer par New Folder with Selection + déplacement des
            photos »).
            - `LibrarySource.move(_:toFolder:)` et `moveToNewFolder(_:named:in:)`, capacité
              `.moving` (dossiers seulement). Une étape `FileStep.move` d'`UndoableSteps`, comme
              la suppression et la copie : l'annulation remet chaque fichier à sa place et retire
              le dossier créé s'il ne contient plus rien (`.DS_Store` mis à part) ; le rétablir le
              recrée. Image › New Folder with Selection… (⌃⌘N, comme le Finder) et menu
              contextuel des vignettes, dans la grille d'un dossier ; pas depuis l'éditeur, dont
              la photo ouverte reste dans son dossier. Le dossier est créé dans celui que la grille
              montre (`query.folderPath`), et les photos y restent visibles, la grille d'un dossier
              listant ses sous-dossiers.
            - Image, sidecar et paire RAW + JPEG bougent ensemble, quelle que soit la moitié
              choisie (contrairement à la suppression, qui suit ce que la grille montre) : une
              paire séparée en deux dossiers ne serait plus une paire. Une photo bouge entière ou
              pas du tout, et rien n'est écrasé : un nom pris laisse la photo en place, les autres
              bougent, l'erreur n'est montrée que si rien n'a pu bouger.
            - Identité vérifiée par les tests : même identifiant, mêmes décisions, toujours en
              paire après un nouveau scan (le sidecar porte l'identifiant). Le catalogue est mis à
              jour sur-le-champ (`CatalogStore.relocate`, colonnes de chemin seulement), sans
              attendre le scan ; la clé de `PreviewCache` (identifiant, date de l'original,
              recette) ne change pas.
            - Les photos sont retrouvées dans le catalogue, pas dans le listage : le glisser part
              aussi de Keywords, Dates ou d'un filtre enregistré. Des photos d'une autre bibliothèque
              (Photos, un autre dossier racine) déposées sur un dossier ne bougent pas, sans
              message. Déplacer d'un dossier racine à un autre est laissé de côté : deux catalogues
              de dossier, deux accès sécurisés, et l'identité à faire suivre de l'un à l'autre.
            - Vérifié : 4 tests (`FolderPhotoFilingTests`), suite LibraryKit verte, appli
              construite. À vérifier à l'écran : le dialogue de nom, le dépôt et l'ouverture d'un
              dossier fermé survolé dans la barre latérale.
            - Incident en essayant cette branche : le dossier « Jonna » de Michaël a disparu de la
              barre latérale (« Bizarrement je ne vois plus mon dossier "Jonna" que j'avais
              ajouté »). Cause : la build de `main` (migration v13 non commitée d'une autre
              session) puis celle du worktree (v12) partagent le même `catalog.sqlite` ; en Debug,
              `eraseDatabaseOnSchemaChange` a pris la migration inconnue pour un schéma changé et
              tout effacé, dossiers ajoutés compris (rien de perdu dans les sidecars ; index Photos
              reconstruit en 43 s). Corrigé à sa demande (« fais les corrections 1 et 2 ») :
              1. La liste des dossiers ajoutés sort du catalogue : `FolderList`, `Folders.json`
                 d'Application Support, donnée de l'utilisateur comme les filtres enregistrés.
                 `LibraryCatalog.load()` en remet la ligne `folder` dans un catalogue qui l'a
                 perdue (`CatalogStore.ensure`), et les photos reviennent du dossier et des
                 sidecars sous leurs identifiants. Sans liste encore, elle est prise une fois dans
                 le catalogue.
              2. Un catalogue migré plus loin par une autre build n'est plus ouvert ni effacé
                 (`CatalogStoreError.newerSchema`, vérifié avant toute migration, en Debug comme en
                 Release) : l'appli tourne sur un catalogue en mémoire et le dit une fois
                 (« Catalog Not Opened »).
              Vérifié : 3 tests (`FolderListTests`), suite LibraryKit verte (399), appli construite.
            - Bug vu par Michaël au premier essai : « J'ai glissé déposé dans un autre dossier une
              photo. La 1ère fois : ça n'a rien fait. La 2ème fois : l'appli est en Not
              responding ». Échantillon (`sample`) : `dropDestination(for: PhotoDrag.self)` demande
              les éléments du dépôt, AppKit résout aussi le fichier promis par le glisser
              (`NSItemProvider.loadURLSynchronously`), qui s'écrit sur l'acteur principal, lequel
              attend le dépôt. Même chemin que le dépôt sur un album, donc sans doute là depuis le
              partage (30/11). Correctif : le glisser retient ses identifiants au départ
              (`InAppPhotoDrag`, grille et éditeur) et la barre latérale prend les photos par un
              `DropDelegate` (`InAppPhotoDrop`) qui ne regarde que les types annoncés, sans rien
              lire du presse-papiers ; albums et dossiers. Leçon, à côté de celle du 30/11 : un
              dépôt dans l'appli ne doit jamais lire les éléments d'un glisser parti de l'appli.
              (La première fois, rien : sans doute un dépôt sur Jonna même, qui n'a pas de sous-dossier et où la photo était déjà ; à confirmer.)
            - Michaël : « c'est normal que l'encadré du dossier vers lequel on déplace soit petit ? (peu
              de padding) ». L'encadré épousait le libellé (coins de 5 points), loin de la forme de
              la sélection. Option retenue (« fais la 1 ») : `listRowBackground`
              (`DropTargetHighlight`), qui couvre toute la ligne, indentation comprise ; à 10 points
              de chaque bord et coins de 8, il a la largeur et la hauteur de la sélection (sonde
              hors écran, macOS 27.2). Vaut pour toutes les lignes qui prennent un dépôt : albums,
              dossiers d'albums, mots-clés, dossiers sur disque. Écartée : la surbrillance de dépôt
              d'AppKit, non exposée par SwiftUI pour un dépôt sur une ligne.
            - Michaël : « si je déplace vers un dossier en relachant vite le bouton de souris plutôt
              que d'attendre un peu sur le dossier de destination, rien ne se passe » (déjà avant
              l'encadré). Journal de chaque étape du dépôt (`InAppPhotoDrop`) : les dépôts ratés
              n'arrivent jamais (`performDrop` pas appelé). Cause : la ligne survolée était un
              `@State` de la barre latérale ; l'écrire à l'entrée reconstruisait toutes les lignes,
              donc la cible du dépôt sous le pointeur, et un relâcher pendant ce temps tombait à
              vide. (SwiftUI dit « exited » puis « entered » sur la même ligne toutes les 8 ms
              pendant le survol, avant comme après le correctif : c'est sa façon de faire dans une
              `List`, pas la cause.) Vérifié par Michaël : « ça a marché à tous les coups ».
              Correctif : la ligne
              survolée et l'attente avant ouverture vivent dans un objet observé
              (`SidebarDropState`) que le corps de la barre latérale ne lit pas ; seul le fond de
              ligne (`DropTargetHighlight`) le lit. Leçon : rien de ce qui change pendant un glisser
              ne doit être lu par la vue qui porte les cibles de dépôt.
            - Michaël : « Au survol des dossiers pendant le glisser déposé, parfois la surbrillance
              est claire parfois un peu plus sombre ». Sonde (glisser simulé par un `NSDraggingInfo`
              factice sur la `NSOutlineView`) : AppKit dessine sa propre surbrillance de dépôt, de
              la forme de la sélection, à la couleur d'accent, sur une ligne simple comme sur une
              ligne parente, et sans rien de notre part. Elle manque, selon toute vraisemblance,
              près des bords d'une ligne, où AppKit vise l'entre-deux-lignes alors que SwiftUI donne
              le dépôt à la ligne : seule notre teinte (accent à 30 %, plus sombre) restait.
              Correctif : notre teinte prend la couleur d'accent pleine, celle d'AppKit ; reste une
              nuance possible, le texte qu'AppKit passe en blanc et pas nous. Michaël : « c'est
              bon, la couleur est la même maintenant ».
            - Michaël : « je ferme l'appli, je la rouvre, je tombe sur le dossier Jonna / 2021 / 04
              […] Je clique sur Jonna / 2021 / 11 -> j'ai une double sélection dans la sidebar ».
              Deux essais A/B (sans `listRowBackground`, puis lignes de dossiers sans cible de
              dépôt) : toujours là, donc pas de cette branche (sans doute aussi sur main, déjà vu
              sur sa première capture). Journal de la `NSOutlineView` : 18 `NSTableRowView` pour 17
              lignes, l'orpheline posée sur « 04 », `isSelected`, que la liste ne suit plus ; pour
              AppKit seule la ligne cliquée est sélectionnée. Elle naît au lancement : la sélection
              rétablie est donnée à la `List` pendant que les lignes au-dessus s'insèrent (8, 11, 17
              lignes : sous-dossiers listés après le scan). Bug de SwiftUI ; Michaël : « ça pourrait
              être un bug de MacOS ?? ». Options proposées : retarder la sélection de la liste
              (retenue : « très bonne idée. A garder en mémoire pour potentielle correction future
              avec les mises à jour du système »), retirer les vues orphelines par AppKit, ou ne
              rien faire et le signaler à Apple. Correctif : la `List` reçoit `listSelection` ; un
              clic la change à l'instant, une sélection venue d'ailleurs ne lui est donnée que
              100 ms après que sa ligne est listée, dossiers au-dessus ouverts
              (`showSelection(once:)`, `SidebarItem.isInOutline` : Map, filtres enregistrés,
              appareils et imports, hors des arborescences, tout de suite). La grille montre le bon
              dossier dès l'ouverture, seule la barre latérale attend. Vérifié par Michaël (« plus
              de double sélection !! ») et par le journal : 17 vues pour 17 lignes.
              **À revérifier à chaque mise à jour de macOS** : retirer le délai, rouvrir sur un
              sous-dossier, cliquer sur un autre ; si le bug a disparu, retirer `listSelection`.
      - [x] **« All Files » en première entrée de la section Folders** : toutes les photos de
            tous les dossiers dans une grille. Ce n'est pas la mosaïque de tout abandonnée le
            13/11/2026 (voir « All Photos » réduite à la carte) : ses deux raisons ne valent pas
            ici, les dossiers ont tous les mêmes fonctions, et les dates viennent du catalogue
            SQLite, pas de PhotoKit (1,3 s pour 74 000 photos). Mécanique à choisir : celle de
            `CombinedLibrarySource` limitée aux dossiers, ou une seule requête du catalogue sur
            toutes les racines. À mesurer (Benchmarks) avant de trancher.
            - Fait le 3/12/2026 à la demande de Michaël (« On passe à "All files" ? »), par la
              source combinée : `CombinedLibrarySource(listsEverything:)` liste tout sans groupe,
              période ni mot-clé ; `LibraryCatalog.allFiles`, une cinquième vue de chaque dossier
              (`allFilesFolderViews`), sans la photothèque Photos. Écartée, une requête du
              catalogue sur toutes les racines : une source de plus à écrire (accès sécurisés,
              sidecars, aperçus de chaque dossier), là où la combinaison route déjà chaque photo
              vers son dossier (décisions, édition, suppression, copie).
            - Mesure (Debug, test temporaire, 3 dossiers factices de 20 000 photos) : premier
              tissage de 60 000 photos 120 ms ; 690 ms après un changement d'ordre, tri des
              sources factices compris, le tissage lui-même hors de l'acteur principal.
            - Ligne « All Files » en tête de Folders dès qu'il y a un dossier, `LibrarySelection.allFiles`
              (retenue au relancement). Ce que la grille offre : ce que tous les dossiers savent
              faire, moins New Folder with Selection (pas de dossier où le créer) ; tris par date
              seulement, comme toute grille tissée ; Show in Finder (`hasFileURLs` vrai quand tous
              les membres ont des fichiers). Pas de filtre enregistré depuis All Files
              (`FilterPreset.Library` ne le nomme pas).
            - Vu en passant, laissé tel quel : `byKeyword` manque dans `orderedSources`
              (`LibraryCatalog`), donc l'ordre chronologique choisi dans Settings n'atteint peut-être
              pas la grille de Keywords. À vérifier.
      - [x] **Recherche sur le nom des dossiers**, « comme on a la recherche des noms d'albums
            pour Apple Photos » : le champ Filter Albums repris pour la section Folders (sans
            casse ni accents, chaque mot compte, sous-dossiers ouverts le temps de la recherche,
            identifiants propres aux lignes filtrées, voir `SidebarItem.filteredID`). Rendre
            générique ce qui a été fait pour les albums (`PhotosAlbumSearch.tree`) plutôt que le
            dupliquer.
            - Fait le 3/12/2026 à la demande de Michaël (« on passe à la recherche des
              dossiers »). Règle commune aux deux filtres, `OutlineSearch` (LibraryKit) : un nœud
              est gardé s'il peut être choisi et que chaque mot est dans son nom ou celui d'un nœud
              au-dessus, ou s'il contient un nœud gardé. Elle couvre les albums (seul un album se
              choisit : un dossier d'albums vide n'est jamais gardé) et les dossiers sur disque
              (chacun se choisit, avec ou sans sous-dossier) ; `PhotosAlbumSearch.tree` passe par
              elle, ses tests inchangés. La barre latérale l'applique directement à ses lignes
              (`SidebarItem.found(in:by:)`, identifiants `filteredID` pour la même raison que les
              albums), le nom du dossier ajouté comptant comme un dossier au-dessus.
            - Champ « Filter Folders » sous All Files, dès qu'il y a plus d'un dossier à choisir
              (plusieurs dossiers ajoutés, ou des sous-dossiers) ; « No Folders Found » sinon ;
              Retour ouvre le premier trouvé ; les dossiers trouvés s'ouvrent le temps du filtre
              (`expansion(showing:collapsed:)`, commune aux albums et aux dossiers).
            - Le 16/12/2026, question de Michaël sur une capture de la section Folders (le champ
              entre All Files et le premier dossier) : « Tu penses que ça ferait moins bizarre
              d'avoir la case de filtre de dossiers tout en haut (au-dessus de All Files) d'un
              point de vue visuel, même si c'est un peu moins logique ? ». Le champ coupait la
              liste en deux ; il passe en tête de section, comme « Filter Albums » est déjà la
              première ligne sous Albums (règle commune : le champ en tête de ce qu'il filtre),
              All Files restant affiché pendant le filtre. Variante essayée à sa demande : le
              champ caché derrière une loupe après le titre (« Folders », « Albums »), ouvert au
              clic, refermé par Échap. Rejetée par Michaël : « c'est très peu visible » (la loupe
              prend le gris tertiaire et la petite taille de l'en-tête de section ; plus visible,
              elle détonnerait à côté du titre). Retenu : champ toujours visible en haut. Une
              loupe à droite de l'en-tête était exclue d'emblée : le bouton de repli de la
              section s'y dessine au survol.
      - [x] **Importer des fichiers du Finder** (question de Michaël : « Tu penses que c'est une
            fonction utile de pouvoir importer individuellement des fichiers ? »). Le besoin est
            réel (photo reçue par Mail ou AirDrop, « Ouvrir avec », dépôt sur l'icône du Dock),
            mais le modèle de Photomator (des fichiers dispersés référencés sur place) est ce qui
            a perdu cet utilisateur, et il heurterait le bac à sable : l'accès à un fichier choisi
            ne donne pas son dossier, donc ni sidecar à côté ni surveillance (les « related
            items » d'Apple ne couvrent que le même nom avec une autre extension, `IMG.qaama`,
            pas `IMG.jpg.qaama` ; à vérifier). Recommandation : traiter les fichiers du Finder
            comme une source d'import, à la façon d'une carte. Dépôt sur l'appli ou
            File › Import Files…, puis la feuille d'import existante les copie dans un dossier
            de la bibliothèque ou dans Photos, avec album, mots-clés, Last Imports et
            annulation. Limite : une copie, pas une retouche sur place ; une retouche ponctuelle
            sans import (éditeur seul, puis export) pourrait venir plus tard. Pas encore tranché
            par Michaël.
            - Premier pas fait le 3/12/2026, demandé par Michaël : « Déjà ça serait bien de pouvoir
              glisser depuis le finder (ou autre) une image et déposer vers un dossier dans
              Qaama ». Une image déposée d'une autre appli sur un dossier ou un sous-dossier de la
              barre latérale y est copiée (`FolderLibrarySource.add(_:toFolder:undoManager:)`,
              `PhotoFiles.copy`), avec la règle de l'import d'une carte
              (`CameraImportFiles.placement` : même nom et même taille, rien ; nom pris,
              « IMG_1 2.jpg ») ; l'annulation met les copies à la Corbeille. Côté barre latérale,
              `PhotoDrop` (ex-`InAppPhotoDrop`) garde les photos de l'appli d'abord, sans lire le
              presse-papiers, et ne lit les éléments que d'un glisser venu d'ailleurs ;
              `DroppedImages` prend le fichier lui-même quand le glisser donne son emplacement (le
              Finder), sinon une copie dans un dossier temporaire (navigateur, Photos), retirée
              ensuite. Le sidecar d'une image glissée du Finder n'est pas copié : le bac à sable
              ne donne accès qu'aux fichiers glissés. Non faits, sans demande à ce jour : un dossier
              entier, et l'import par la feuille d'import (File › Import Files…).
            - Dépôt sur la grille du dossier affiché, demandé par Michaël le même jour (« il faudra
              gérer un déposer sur la mosaïque en cours (si on est dans un dossier) ») : capacité
              `.adding` et `LibrarySource.add(_:toFolder:undoManager:)` (dossiers seulement ; All
              Files ne l'a pas, faute de dossier où copier), copie dans le sous-dossier montré
              (`query.folderPath`). Le dépôt est posé sur le contenu de la grille, à l'intérieur de
              la vue de défilement (autour, elle perdrait le fondu sous la barre d'outils) ; ce
              contenu fait au moins la hauteur visible. Les photos de la grille elle-même sont
              refusées sans rien lire (`PhotoDrop` sans `perform`). Liseré d'accent pendant le
              survol, lu par une feuille seule (`GridDropState`), pour ne rien reconstruire de la
              grille pendant un glisser (leçon de la barre latérale). Benchmark des vues (filtre
              grid), avant et après sur la même machine, Qaama ouvert à côté : égal au bruit près
              (ex. `grid-only/select-one` 24,9 contre 23,5 ms) ; `grid/toggle-sidebar` instable
              dans les deux passages (p95 1,3 et 1,5 s), sans conclusion possible.
      - [x] **Déposer des images d'une autre appli dans la photothèque Photos** (Michaël, le
            3/12/2026 : « Il faudra peut-être faire la même chose pour importer des photos vers
            Apple Photos (vers un album (ou all photos) dans la barre latérale ou la grid (all
            photos ou album)) »). Sur la ligne Photos ou un album de la barre latérale, et sur la
            grille de Photos ou d'un album : création des photos dans Photos, ajoutées à l'album
            visé. À reprendre de l'import d'une carte vers Photos, qui sait déjà créer des photos
            depuis des fichiers, les ranger dans un album, réunir RAW + JPEG en une photo, ne pas
            réimporter et annuler (`CameraImport`, `PhotosLibrarySource.registerImport`). Même
            `LibrarySource.add`, avec un album à la place d'un chemin, ou une méthode à part : à
            trancher.
            - Fait le 3/12/2026 (« vas-y, fais-le maintenant »). Même `LibrarySource.add`, le chemin
              ignoré par Photos, qui ajoute à ce qu'il montre : l'album de l'utilisateur affiché,
              Favoris (les photos y deviennent favorites, `PhotoKitAssetChanges.create(isFavorite:)`),
              sinon la photothèque. `DroppedPhotos` (testé sans PhotoKit) réunit un RAW et le JPEG
              de même nom du même dossier en une photo et copie chaque fichier dans un dossier
              temporaire : Photos prend ses fichiers (`shouldMoveFile`), les fichiers déposés
              doivent rester. Création par l'import d'une carte, photo par photo ; annulation par
              `deleteImported` (Photos demande). Pas de garde contre la réimportation, faute de
              savoir qu'un fichier déposé a déjà été importé. Barre latérale : Photos et Favoris
              (rôle `photosLibrary`, l'album plutôt que sa source, faite au premier dépôt et non
              pendant la liste des lignes) prennent les images d'ailleurs, les albums aussi en plus
              des photos de l'appli ; les grilles de Photos et des albums par la capacité `.adding`.
              Recently Deleted, Map, Dates, Keywords et All Files ne la prennent pas. À vérifier à
              l'écran (PhotoKit hors des tests).
      - [x] **Copier entre Photos et les dossiers par glisser-déposer** (Michaël, 3/12/2026 : « Ca
            vaudrait le coup de pouvoir déplacer (ça copierait je pense) une photo de Apple Photos
            vers un dossier par glisser déposer au sein de l'application ? », puis « oui, vas-y avec
            la version simple. Bien penser à ajouter un petit icône "+" quand on glisse avec la
            souris. Et penser aussi à l'inverse, qu'une photo de dossier peut être glissée (copiée)
            dans Apple Photos »). Ma réponse : oui, en copie (déplacer supprimerait de Photos, qui
            le demande à chaque fois), et c'est un début de sortie d'iCloud.
            - `LibrarySource.copy(_:from:toFolder:undoManager:)` (capacité `.adding`) et
              `recipeData(for:)` (la recette sans les pixels : le sidecar d'un dossier, les données
              d'ajustement de Photos quand elles sont de Qaama). Dans un dossier
              (`PhotoFiles.copy(_ photo:into:)`) : les originaux écrits par la bibliothèque
              d'origine (`writeOriginalFiles`, iCloud compris), un nom libre pour tous les fichiers
              d'une paire (« IMG_1 2.RAF » avec « IMG_1 2.JPG »), rien quand tout est déjà là à la
              même taille, et un sidecar neuf (nouvel identifiant) avec favori, note, drapeau,
              mots-clés, recette, date et lieu en correction seulement s'ils diffèrent du fichier.
              Dans Photos : `DroppedPhotos` puis `create` (qui prend maintenant note, date et lieu),
              sans la recette, que Photos voudrait rendue.
            - Barre latérale : `InAppPhotoDrag` retient la bibliothèque d'origine, et le dépôt
              propose une copie (« + » du pointeur), un déplacement dans le même dossier, ou
              `.forbidden` (photos de Photos sur Photos). Sur un dossier : déplacement des photos
              du dossier, copie des autres ; sur un album : les photos de Photos y entrent, celles
              d'un dossier sont copiées dans la photothèque et l'album ; sur Photos et Favoris :
              copie des photos de dossier. Un test de la copie d'un dossier vers un autre (paire,
              note, mots-clés, recette, nom pris, annulation) ; Photos à vérifier à l'écran.
            - Laissé pour plus tard, comme convenu : l'image rendue des retouches faites dans
              Photos, et une barre de progression pour les téléchargements d'iCloud (journal
              seulement).
            - Bug vu par Michaël le 23/12/2026 : « En déplaçant les photos d'Apple Photos vers la
              barre latérale, j'ai fait planter l'appli on dirait. Le "déposé" ne se finit jamais et
              reste en surcouche sur tout le système ». Pas un plantage, un interblocage
              (`sample`), au simple survol : une ligne qui ne prend pas les photos (dossier
              d'albums, Albums, mots-clés, en `dropDestination(for: AlbumDrag.self)`) n'annonce
              aucun type du glisser, et SwiftUI regarde alors si le fichier glissé est du type
              attendu (`DropInfo.hasItemsConforming`, `canReadObject` sur `NSURL`), donc lit son
              adresse : une promesse écrite sur l'acteur principal, qui l'attend. Reproduit hors
              écran (vrai élément `draggable` de SwiftUI, `NSDraggingInfo` factice). Correctif :
              ces lignes passent par `SidebarItemDrop`, qui annonce aussi le type des photos pour
              les refuser sans rien lire ; l'album ou le mot-clé glissé est retenu au départ
              (`InAppSidebarDrag`), car `itemProviders(for:)` passe par une promesse de fichier et
              levait une exception dans la sonde. Leçon, qui complète celle du premier blocage : ne pas lire
              les éléments ne suffit pas, une cible qui n'annonce pas le type des photos les fait
              lire par SwiftUI. À vérifier par Michaël dans l'appli, avec le déplacement d'un album
              et d'un mot-clé.
            - Ouverture d'un dossier d'albums fermé sous des photos, proposée après ce bug et acceptée
              par Michaël le 23/12/2026 (« oui, ajoute l'ouverture des dossiers d'albums au
              survol »). La ligne refuse toujours les photos : l'ouverture sert à atteindre un album
              du dossier. Vu à la sonde : sur une ligne qui refuse (`.forbidden`), SwiftUI dit
              « exited » juste après chaque « entered » (151 fois en 1,2 s de mouvement), puis plus
              rien quand le pointeur s'arrête, donc l'attente, annulée à chaque sortie, n'aboutissait
              jamais. L'attente (`SidebarDropState.wait`) ne croit plus cette sortie et regarde à la
              fin si le pointeur est encore là où la ligne l'a vu entrer en dernier, bouton enfoncé.
              Vérifié à la sonde (pointeur immobile, en mouvement, parti, bouton relâché, dépôt sur
              un album du dossier ouvert) ; à vérifier par Michaël dans l'appli.
      - [ ] **Étudier des collections virtuelles pour les photos des dossiers** (piste 2,
            Michaël : « intéressante à étudier pour la suite (avantage / défauts, etc.) »), à la
            façon des collections de Lightroom. Questions à trancher : stockage (fichier JSON
            d'Application Support comme `FilterPresetStore`, jamais le catalogue, qui doit rester
            reconstructible ; ou une entrée dans le sidecar, portable) ; mélange ou non de photos
            de Photos et de dossiers dans une même collection ; sort d'une photo déplacée ou
            renommée hors de l'appli ; recouvrement avec les mots-clés hiérarchiques et les
            filtres enregistrés, qui répondent déjà en partie au besoin ; positionnement (Qaama
            deviendrait un vrai gestionnaire de catalogue).

- [ ] **Fenêtre qui saccade quand elle zoome** (signalé par Michaël le 4/12/2026 : « Niveau
      performance, la fenêtre n'est pas toujours très réactive. […] Je double clique dans son
      titre pour l'agrandir à la taille de l'écran -> résultat : ça saccade beaucoup. Si je
      re-double clique pour la remettre à sa taille d'origine -> ça saccade beaucoup à nouveau.
      Ce n'est pas le cas avec Photomator par exemple. »).
      - [x] Cause (4/12/2026). AppKit anime le zoom dans `zoom(_:)` (un seul tour de boucle, une
            étape par image de l'écran) et l'annonce comme un redimensionnement à la main
            (`willStartLiveResizeNotification`). `GridWidthSettler` levait donc l'épingle et la
            mosaïque suivait en direct, alors qu'un zoom fait des pas de plusieurs centaines de
            points : à chaque pas la grille paresseuse refait ses rangées, se retrouve à un autre
            endroit de la photothèque (même décalage, autres colonnes) puis revient à sa place.
            Trace d'un agrandissement au milieu de 74 000 photos : 3 500 à 6 800 cellules
            construites pour une soixantaine à l'écran.
      - [x] Scénario `window-zoom` du banc des vues (`WindowZoomScenarios`) : fenêtre de
            1100 × 700 zoomée à l'écran (1800 × 1052) et retour, mosaïque en haut, au milieu et à
            la fin ; nombre d'étapes de l'animation, plus longue attente entre deux étapes, travail
            restant une fois la fenêtre à sa taille ; et les deux mêmes tailles sans animation.
            L'animation dure 365 ms : 22 étapes au plus sur un écran à 60 Hz.
      - [x] Correctif : pendant une animation de la fenêtre, la mosaïque est tenue entière,
            largeur et hauteur, contre le coin haut gauche, et prend sa taille une seule fois
            quand la fenêtre a la sienne (`didEndLiveResizeNotification`). Tenue en largeur
            seulement, elle refaisait encore sa mise en page à chaque étape (la hauteur change) :
            30 à 100 ms par étape. Un redimensionnement à la main suit toujours en direct : c'est
            un bouton de souris enfoncé qui le distingue, hors second appui d'un double clic
            (`GridWidthSettler.liveResizeIsByHand`). Journal `.notice` à chaque animation
            (durée, taille tenue).
            - Mesures (Debug, 74 000 photos ; la Release donne les mêmes, le temps est celui de
              SwiftUI). Avant : en haut 8 à 12 étapes de 46 à 79 ms ; au milieu 3 à 4 étapes,
              190 ms à 1,9 s chacune (2 à 3 s pour agrandir) ; à la fin 4 étapes de 170 à 220 ms.
              Après : 13 à 17 étapes, la première de 45 à 70 ms, les suivantes de 15 à 30 ms
              (8 à 9 étapes de 40 à 50 ms pour l'agrandissement à la fin, voir plus bas) ; puis,
              fenêtre à sa taille, 30 à 65 ms en haut, 110 à 320 ms au milieu, 90 à 160 ms à la
              fin pour refaire les rangées.
            - Au passage : sans animation (Reduce Motion), l'élargissement était pris pour
              l'inspecteur qui se replie, et la mosaïque mise en page deux fois (à sa largeur plus
              280, puis à la bonne) : 420 ms au lieu de 270. La prédiction ne vaut plus que si la
              hauteur n'a pas changé.
      - [ ] **Reste : la première mise en page après un grand changement de largeur, loin du haut
            de la photothèque** : 1,3 à 1,6 s au premier agrandissement au milieu (4 500 cellules),
            450 ms au premier retour ; les suivants 110 à 320 ms. Avant le correctif c'était le cas
            de chaque agrandissement, pendant l'animation. Ce que montre la trace : après le
            changement de largeur la grille garde son décalage, donc montre d'autres photos (à la
            fin de la photothèque quand elle s'élargit, le contenu ayant raccourci) ;
            `scrollTo(id:)` la ramène, atterrit à 1 014 138 pt puis corrige à 915 096, et parcourt
            les 99 000 pt d'écart rangée par rangée. Hypothèse : les hauteurs de rangées estimées
            datent de l'ancienne largeur (196 pt à 3 colonnes, 185 à 7), l'estimation de la place
            d'une rangée lointaine est fausse de 10 %, et SwiftUI comble un écart de cette taille
            en marchant plutôt qu'en sautant. Un saut ordinaire, à largeur stable, coûte 60 à
            100 ms dans les deux sens, même vers des mois jamais affichés.
            - Essais sans effet ou pires (sonde, même scénario) : demander la place dans la même
              mise à jour que la largeur (ignoré : la grille se met quand même en page à l'ancien
              décalage) ; aller d'abord en haut (ignoré de même) ; retarder le retour de 0 ou
              30 ms (même marche) ; positionner `ScrollPosition` sur la rangée avant de changer la
              largeur (SwiftUI garde alors la rangée lui-même, en marchant : 3 780 cellules, et
              250 ms aux zooms suivants au lieu de 110) ; une nouvelle identité (`.id`) pour la
              `LazyVGrid` à chaque largeur (la grille construit toutes les cellules en cherchant
              la rangée : sonde bloquée, à ne pas refaire).
            - Pistes non faites : des rangées de hauteur fixe quelle que soit la largeur (les
              estimations ne vieilliraient plus, mais les vignettes ne rempliraient plus la
              largeur : choix visuel) ; ne garder dans la grille que les mois proches de ce qui
              est affiché (déjà notée le 17/11) ; une mise en page à nous (`Layout` ou
              `NSCollectionView`), qui connaît la hauteur de chaque rangée.
      - [ ] **Reste : l'agrandissement quand la mosaïque est à la fin de la photothèque**, 8 à 9
            étapes de 40 à 50 ms (4 étapes de 170 à 220 ms avant). Trace : à chaque étape la vue de
            défilement tenue voit sa marge du haut (les 52 pt de la barre d'outils) tomber à 50, 7,
            0, 20, 41… puis revenir à 52, et son décalage bouger d'autant et revenir : la fenêtre a
            déjà grandi quand SwiftUI replace la vue, qui se trouve un instant plus bas, hors de la
            barre. En haut et au milieu ce va-et-vient ne coûte rien de mesurable ; à la fin le
            contenu est calé en bas et la grille refait sa mise en page. Non traité ; à regarder à
            l'écran (un tressautement de 52 pt serait visible s'il était affiché entre les deux).
            Autre constat de la même séance, non traité : au repli de la barre latérale la sonde
            montre deux prédictions de largeur par repli (858 → 859, puis 859 → 1078), donc une
            mise en page de trop ; donner au délai de 100 ms le temps perdu dans une mise en page
            longue n'y change rien (essayé, retiré).
      - [x] **La bande vide quand la fenêtre s'agrandit : laissée ainsi** (Michaël, 9/12/2026,
            après essai : « Laisser ainsi. »). Les options (2) et (3) ne sont pas faites. La mosaïque
            tenue reste à sa taille en haut à gauche pendant les 365 ms de l'animation, puis
            remplit la fenêtre d'un coup : le défaut qu'il avait relevé le 17/11 pour la barre
            latérale (« une grande zone blanche […] puis la mosaïque qui s'y place d'un coup »),
            corrigé alors en plaçant la mosaïque d'abord. Ici il faudrait connaître la taille
            d'arrivée dès la première image, et AppKit ne la donne qu'au délégué de la fenêtre
            (`windowShouldZoom(_:toFrame:)`), qui est celui de SwiftUI. Options : (1) laisser
            ainsi ; (2) supposer que la fenêtre va au cadre visible de l'écran et le vérifier sur
            la première étape de l'animation (même direction), sinon tenir comme aujourd'hui : une
            heuristique, sans API privée ; (3) glisser notre objet comme délégué de la fenêtre, qui
            relaie tout à celui de SwiftUI : la taille exacte, mais un contournement de SwiftUI.
      - [x] Essayé dans l'app par Michaël le 9/12/2026 : « C'est beaucoup mieux en tout cas. »
            Il n'a rien dit du redimensionnement à la main, de l'estompage sous la barre d'outils
            pendant l'animation, ni d'un tressautement à la fin de la photothèque : pas de défaut
            signalé, pas de confirmation non plus. Le journal dit ce que la fenêtre a fait :
            `Window animated to … in … ms, the grid held at …`.

- [x] Dossier d'albums de Photos sélectionnable (16/12/2026). Demande de Michaël : « le clic sur
      un dossier d'album pourrait montrer toutes les photos de tous les albums et sous-dossiers
      de ce dossier ? » ; arbitrage, à la question de ce qu'on y garde : « consultation et
      réglages seulement ». Photos, lui, montre les albums du dossier en vignettes.
      - PhotoKit ne liste pas un `PHCollectionList` : `PhotosFolderMembers` parcourt le dossier et
        ses sous-dossiers hors de l'acteur principal, réunit les identifiants des photos de leurs
        albums (chacune une fois), et la bibliothèque est listée avec `localIdentifier IN`, comme
        une recherche : tris, filtres, corbeille et frise restent ceux de la bibliothèque.
      - Le listing, fait d'identifiants, ne voit pas une photo ajoutée à un des albums : la
        source garde les résultats de PhotoKit des albums et des dossiers et liste à nouveau
        quand l'un gagne ou perd des éléments.
      - Capacités : `[.editing]` seulement (ni note, ni favori, ni mots-clés, ni suppression,
        copie, import ou dépôt : à quel album irait la photo ?). Pas de préréglage de filtre
        enregistrable depuis un dossier pour l'instant.
      - [ ] À mesurer dans l'app sur un gros dossier : le journal donne `Folder of albums: N albums
            in M folders, P photos` puis `Fetched … in …`.
- [x] Note dans la barre d'outils (16/12/2026). Michaël, capture de Photomator à l'appui :
      « Peut-être que ça serait une bonne idée d'avoir ce menu d'ajustement de note dans la
      toolbar ? », puis « vas-y, fais-le maintenant ». Une étoile à côté du cœur (grille et
      éditeur), menu des cinq notes et Remove Rating, partagé avec les autres menus
      (`RatingMenuItems`). Dans la foulée : « De manière générale, peut-être qu'on supprime les
      étoiles vides pour garder que les remplies » : ★★★ au lieu de ★★★☆☆ dans les menus ; les
      étoiles cliquables de l'inspecteur gardent les vides, sans lesquelles on ne peut pas
      cliquer plus haut.
- [x] Précédent / Suivant devant le titre (16/12/2026). Michaël, sur une capture où ‹ › suivaient
      le titre et son sous-titre : « Faudrait il placer les boutons précédent suivant à gauche de
      la toolbar ? ». Les guidelines (et le Finder) les mettent au bord gauche, devant le titre.
      - Sonde : c'est le `ControlGroup` qui les envoyait après le titre, près du curseur, dès que
        le titre a un sous-titre ; `.toolbarTitleDisplayMode(.inline)` n'y change rien. Deux
        `ToolbarItem` simples en `.navigation` passent devant le titre, dans une capsule faite
        par le système (`HistoryToolbarItems`).
      - Le calendrier qui suit rejoint leur capsule : un `ToolbarSpacer` y est ignoré, et
        `sharedBackgroundVisibility(.hidden)` le dessine sans verre. Michaël a choisi la capsule
        unique ‹ › 📅 (option A), plutôt que le calendrier à droite ou sans capsule ; les deux
        capsules retenues le 2/12 ne se font plus devant le titre.
      - Vu par Michaël dans l'app : « C'est beaucoup mieux ! ».
- [x] Dossiers de presets d'ajustements (16/12/2026). Demande de Michaël : « Pour les
      ajustements, ajouter une notion de dossiers pour les presets -> possibilité de créer des
      nouveaux dossiers, de déplacer un preset dedans, etc. »
      - Stockage : un dossier de presets est un sous-dossier de `Presets/` (Application Support),
        un seul niveau ; le fichier reste lisible et se range aussi à la main dans le Finder.
        `PresetStore` lit le dossier et ses sous-dossiers ; `Preset.id` devient « dossier/nom »
        (deux dossiers peuvent tenir chacun un preset du même nom). Rien à migrer : les presets
        existants sont à la racine, hors dossier.
      - Menu « Apply Preset » : un sous-menu par dossier (dossiers en tête, comme le Finder sait
        les garder), puis les presets hors dossier, puis « Manage Presets… » (aussi dans
        Image › Adjustments), qui remplace le sous-menu « Delete Preset ».
      - Feuille « Manage Presets » (`PresetManagerSheet`) : liste des dossiers dépliables et des
        presets ; New Folder crée « untitled folder » et le renomme aussitôt dans sa ligne, comme
        le Finder ; renommer dans la ligne (menu contextuel, double clic ou Retour, champ partagé
        avec les masques : `InlineNameField`) ; déplacer par glisser sur un dossier (ou sur une
        ligne du dossier visé, racine comprise) ou par « Move To » ; supprimer par le menu ou la
        touche Effacer, sans confirmation, un dossier emportant ses presets. Un déplacement ou un
        renommage ne remplace jamais un autre preset : erreur affichée.
      - Choix : gérer dans une feuille plutôt que dans l'inspecteur, où une liste de presets
        aurait poussé les curseurs vers le bas ; un menu ne peut pas porter de menu contextuel ni
        de glisser-déposer. L'enregistrement passe d'une alerte à une feuille (nom + dossier, le
        dernier dossier choisi proposé), une alerte ne pouvant tenir de menu local.
      - Annulation : renommer, déplacer, créer et supprimer (preset ou dossier) passent par
        l'`UndoManager` de la feuille, chaque inverse enregistrant le sien sous le même nom (Redo
        Move Preset). Enregistrer un preset reste non annulable, comme avant.
      - Vérifié : tests de `PresetStore` (`PresetFolderTests`), rendu des deux feuilles par sonde
        hors écran. Non vérifié dans l'app : clics, glisser-déposer, renommage dans la ligne, et
        quel gestionnaire d'annulation SwiftUI donne dans une feuille (celui de la feuille ou de
        la fenêtre).
      - Leçon de sonde : une feuille attachée ramène la fenêtre hôte sur l'écran (vue à
        (-150, -127)) malgré `UnconstrainedWindow` ; replacer la fenêtre après l'ouverture.
      - Dans la foulée, Michaël sur les boutons Copy / Paste Adjustments de la carte : « et après
        supprimer ces boutons ? Je sais pas s'ils font sens, je crois pas ». Retirés : ils
        doublaient Image › Adjustments (⇧⌘C, ⇧⌘V) et le menu contextuel des vignettes.

- [ ] Extension d'édition pour Photos (`PHEditingExtension`) et extension de partage.
- [ ] HDR (gain map, EDR sur écran compatible), vidéo courte peut‑être.
- [ ] Vidéos dans le flux (demande de Michaël du 21/12/2026 : « que les vidéos apparaissent dans
      le flux […] Il n'y aurait pas les outils d'édition, mais au moins qu'on puisse les consulter
      et qu'elles soient présentes dans la mosaïque »).
      - [x] POC : vidéos de la photothèque Photos (21/12/2026, branche `videos-poc`, worktree à
            part). Arbitrages de Michaël :
            - flèches dans l'éditeur : « le voisin doit pouvoir être une vidéo, on ne les saute
              pas » (j'avais proposé de les sauter d'abord) ;
            - Live Photos dans un dossier (`.HEIC` à côté d'un `.MOV`) : « je pense que c'est un
              cas qui n'arrive jamais », puis, le même jour, après que j'ai cité l'export des
              originaux non modifiés de Photos : « Pas d'importance […] on verra ça uniquement
              en cas de besoin » ; l'appariement n'est donc pas prévu ;
            - filtre Photos / Vidéos : « oui l'ajouter » ;
            - compteurs : « N photos · M videos me paraît bien ».
            Ce qui est fait :
            - listage : le prédicat PhotoKit prend photos et vidéos (`PhotosFetchPredicate.
              mediaPredicate`), `LibraryAsset.isVideo` et `duration` viennent de `PHAsset` ;
              aucun changement de schéma du catalogue ;
            - index Photos élargi aux vidéos (recherche, lieu, carte, Dates). L'historique des
              changements ne dit rien de ce que l'index n'a jamais listé : la première passe de
              chaque lancement compare le nombre d'éléments de la photothèque à celui de l'index
              et, s'ils diffèrent, compare le tout (`PhotosIndexer.update(verifyingCount:)`) ;
            - lecture : `LibrarySource.playerItem(for:)` (PhotoKit `requestPlayerItem`, accès
              réseau permis : lecture en flux depuis iCloud) ; `VideoViewer` joue la vidéo
              par-dessus le canevas de l'éditeur, qui reste en place ; la session d'édition se
              pose sur une vidéo sans l'ouvrir (`EditorModel.isVideo`) : onglet Info seul,
              barre d'outils réduite au favori et à la note ;
            - pas de lecture automatique : la barre d'espace ou le bouton du lecteur, pour que
              parcourir la photothèque aux flèches reste silencieux (choix par défaut, à
              confirmer) ;
            - `AVPlayerView` dans une vue à nous qui ne prend jamais le clavier, au lieu du
              `VideoPlayer` de SwiftUI : une fois cliqué, celui-ci garderait les flèches ;
            - garde-fous : coller des réglages, tourner et exporter en rendu ignorent les
              vidéos d'une sélection ; une vidéo sort (glisser, partager, original) telle quelle ;
            - filtre Media du panneau Filter (`LibraryFilters.mediaKind`, natif dans PhotoKit) ;
              sous-titre « N photos · M videos » (`LibraryCounts`), les vidéos comptées hors du
              fil principal (`countOfAssets(with:)`), un instant après le listage.
            Pas vérifié dans l'appli : je ne l'ai pas lancée, le dépôt principal ayant une
            migration `v14-photos-dimensions` non commitée que ce worktree n'a pas (le
            catalogue partagé aurait été vidé). À essayer par Michaël une fois la branche
            ramenée sur cette migration : lecture d'une vidéo locale et d'une vidéo restée dans
            iCloud, affichage du lecteur par-dessus le canevas, vol de la vignette, note et
            mots-clés sur une vidéo, duplication (ressource `.video`), durée de
            `countOfAssets` sur 74 000 éléments.
      - [x] Dossiers (21/12/2026, à la suite de l'essai du POC par Michaël : « Ça marche très
            bien (juste un peu lent au premier chargement de vidéo mais je pense que c'est normal
            et qu'on ne peut rien y faire) »).
            - listage : `FolderLister` prend les films qu'AVFoundation sait lire
              (`ListedFile.isVideo`, d'après `AVURLAsset.audiovisualContentTypes`) ; les autres
              (Matroska…) ne sont pas listés plutôt que montrés sans pouvoir être lus ;
            - catalogue : migration v15, colonnes `isVideo` (listage) et `duration` (phase B) de
              `item`. Un build plus ancien refuse alors le catalogue (`newerSchema`) et travaille
              sans lui jusqu'à ce que v15 soit sur sa branche ;
            - `VideoMetadataReader` (ImageIOKit, AVFoundation) : taille telle que la vidéo se
              joue (transformation de la piste), durée, date, lieu (ISO 6709), marque et modèle ;
            - une vidéo n'entre pas dans une paire RAW + JPEG du même nom, et n'est appariée à
              aucune image (voir l'arbitrage sur les Live Photos) ;
            - lecture depuis le fichier (`AVPlayerItem(url:)`), vignettes par Quick Look comme
              avant, note et mots-clés dans le sidecar `<fichier>.qaama` ;
            - filtre Media dans les dossiers (donc aussi All Files, la carte et Dates), compteur
              des vidéos, ligne Duration du panneau Info ;
            - fichiers vidéo déposés : copiés dans un dossier, créés comme vidéos dans Photos.
            Essai de Michaël le même jour, sur le build v15 : « Top ça marche bien », puis
            « File > Export ne fait rien du tout » sur une vidéo : l'export en rendu écartait les
            vidéos mais le menu restait actif. Grisé quand la sélection n'a que des vidéos
            (`selectionHasPhotos`) ; Export Unmodified Original reste la sortie d'une vidéo.
            Son export d'un original avait d'abord échoué (`PHPhotosErrorDomain 3311`) : j'avais
            recompilé sous son instance ouverte, rien à corriger dans le code.
            Puis : « Clic droit sur la vidéo devrait proposer "Delete video" au lieu de "Delete
            photo", et adapter le message de confirmation ». Delete, Duplicate et Restore, leur
            confirmation et leur nom d'annulation disent Photo, Video ou Item selon ce sur quoi
            ils agissent (`MediaNoun`, `LibrarySource.noun(of:)`) ; au-delà de 200 éléments
            sélectionnés, Items sans regarder. Puis, avant la fusion : « corrige les libellés
            (date, lieu) pour les vidéos » : Adjust Date & Time of N…, Paste Location to N… et
            la feuille Adjust Date & Time (compte, Previous / Next) suivent le même nommage.
            Puis, à sa demande, Remove N … from Album et « N … selected » du panneau Info aussi.
            Suite, sur ma liste de ce qui restait (21/12/2026), avec les mots de Michaël :
            - « Glisser une vidéo hors de Qaama : le fichier part bien en effet, mais l'annoncer
              en tant que vidéo » : `OutgoingPhoto` a une seconde `FileRepresentation`, `.movie`,
              choisie par `exportingCondition`. Retirée un moment à tort : Michaël voyait le
              dépôt échouer dans le Finder, mais c'était vers `/tmp` même (« ça a l'air de
              fonctionner vers mon dossier Downloads […] ça a marché vers un sous-dossier de
              /tmp »), le Finder journalisant `sandbox_extension_consume failed`. Sans lien avec
              le type annoncé ; pas vérifié si une photo y échoue aussi ;
            - « Panneau info : ajouter toutes les infos qu'on pourrait afficher (type de fichier,
              taille en pixels, débit, si possible appareil et objectif) » : lignes Format (type
              de fichier et codec), Frame Rate et Bit Rate, appareil et objectif lus dans le
              fichier (`VideoMetadataReader.read(_: AVAsset)`). Pour Photos, la vidéo est
              demandée à PhotoKit (`requestAVAsset`), sans réseau tant qu'on ne le demande pas ;
              la clé de l'objectif (`com.apple.quicktime.camera.lens_model`) n'a pas de
              constante dans AVFoundation et n'a pas été vérifiée sur un vrai fichier ;
            - « File > Export : indiquer que les vidéos sont ignorées, sauf si c'est facile de
              faire les options avec redimensionnement comme sur Apple Photos. Mais ce n'est
              peut-être pas le rôle de Qaama de savoir faire de la conversion de vidéo » : la
              feuille dit « N videos left out ». Pas de conversion : `AVAssetExportSession` la
              rendrait faisable (préréglages 480p à 4K), mais c'est une seconde chaîne d'export
              à côté de celle des photos, hors du rôle de l'appli pour l'instant ;
            - « Sur le site web, ajouter le fait que Qaama sait afficher les vidéos (pas les
              éditer) » : ligne Videos du tableau (« View only ») et réponse de la FAQ.
            Pas mesuré : le temps du premier scan d'un dossier qui a des vidéos.
      - [ ] Finitions : durée, codec et cadence dans le panneau Info ; type de fichier exporté
            au glisser (`OutgoingPhoto` annonce `.image`) ; vidéos modifiées dans Photos
            dupliquées avec leur modification ; visionneuse dans Recently Deleted.
- [ ] iCloud (si compte développeur), puis déclinaison iPad si le cœur reste portable.

### Phase 4 — v2 : bibliothèque Cloud (réflexion du 22/11/2026, rien de démarré)

Pas avant la v1. Réflexion menée avec Michaël le 22/11/2026, sans prototype ni mesure : tout ce
qui suit est à vérifier avant de s'engager.

- **Besoin** (Michaël) : « gérer le problème d'espace disque » en ne gardant sur le disque que
  les vignettes, plus les originaux récents et récemment ouverts, le reste étant chargé depuis
  le cloud à l'ouverture d'une photo. C'est d'abord son propre besoin : « éviter que mes données
  soient chez Apple et éviter de payer 10 € / mois juste pour ça (je n'utilise pas le reste de
  l'offre iCloud payante) ». Et cela « pourrait intéresser un public », à condition d'avoir
  « une offre packagée facile + possibilité de choisir son propre hébergement S3 ».
- **Direction retenue : un stockage compatible S3**, dans une bibliothèque Cloud que
  l'utilisateur crée explicitement, à côté des dossiers locaux qui restent ce qu'ils sont.
  Arbitrage de Michaël : « ça ne me dérange pas si les fichiers ne sont plus visibles dans le
  Finder » dans ce cas.
  - Pourquoi S3 plutôt que File Provider (iCloud Drive, Dropbox, Proton Drive montés dans le
    Finder) : avec File Provider, l'éviction appartient au système (une app ne peut évincer
    elle-même que sur iCloud Drive, à vérifier) et le comportement dépend de l'extension de
    chaque fournisseur. Avec S3, la politique de cache est la nôtre et le comportement est
    déterministe.
  - Pourquoi pas un connecteur Proton Drive : pas d'API publique stable pour les tiers à notre
    connaissance (à revérifier, un SDK officiel a été évoqué), et le chiffrement de bout en
    bout oblige à réimplémenter la cryptographie côté client.
  - Ce qui rend le moteur de synchronisation raisonnable : les originaux sont immuables (les
    modifications sont des recettes), donc envoyés une fois et vérifiés par somme de contrôle ;
    Qaama est seul à écrire, les conflits ne touchent que les sidecars entre deux appareils
    (écritures conditionnelles `If-Match`) ; le catalogue se reconstruit en listant le bucket ;
    le versionnement du bucket sert de corbeille (« tout est annulable »).
- **Forme envisagée** :
  - une `S3LibrarySource` derrière `LibrarySource`, rien de propre à S3 hors de LibraryKit ;
  - dans le bucket : originaux, sidecars à côté, vignettes et aperçus aussi (un second
    appareil affiche la grille sans télécharger un original), dans la même disposition qu'un
    dossier local, pour pouvoir tout récupérer avec un outil S3 et l'ouvrir comme dossier ;
  - cache local des originaux, borné, qui garde les récents et les récemment ouverts ; un
    original n'est évincé qu'une fois son envoi vérifié ;
  - client : signature SigV4 maison sur `URLSession` plutôt que le SDK AWS, à trancher par un
    prototype dans `Experiments/` ; clés dans le trousseau.
- **Limites connues** :
  - mise en route peu grand public avec son propre bucket (créer le bucket, saisir des clés) :
    d'où l'offre packagée, qui est un service à opérer (comptes, facturation, support) et un
    projet à part entière ;
  - envois longs de RAW sur une connexion lente : reprise, envoi en plusieurs parties,
    transferts en arrière-plan. Le gros du travail est là ;
  - frais de sortie variables selon l'hébergeur ;
  - état hors-ligne à montrer pour une photo dont l'original n'est pas dans le cache ;
  - une app iOS devient nécessaire (Michaël : « un peu équivalente à l'app desktop de Qaama et
    à l'app Photos d'iOS pour voir sa librairie sur mobile ») : interface à refaire pour le
    tactile, envoi automatique des photos du téléphone malgré les limites d'exécution en
    arrière-plan d'iOS (une extension PhotoKit récente y est consacrée, à vérifier), et compte
    développeur payant.
- **Ordre proposé**, chaque étape utile seule :
  - [ ] bibliothèque S3 sur Mac, avec son propre bucket (règle l'espace disque, valide le
        moteur d'envoi) ;
  - [ ] app iOS en lecture seule (grille, plein écran, notes et drapeaux) sur les mêmes paquets ;
  - [ ] envoi automatique depuis le téléphone, puis édition mobile ;
  - [ ] offre packagée.
- **À préserver d'ici là** : paquets portables (pas d'AppKit dans leur API), rien de propre aux
  dossiers ou à PhotoKit hors de LibraryKit.
- **Sujet séparé, plus petit** : qu'un dossier local placé dans iCloud Drive ne soit pas rapatrié
  en entier par le scan (`MetadataIndexer` lit les en-têtes, ce qui télécharge les fichiers
  absents du disque).

### Phase 5 — Piloter Qaama depuis un agent : App Intents, puis MCP (réflexion du 02/12/2026, rien de démarré)

Pas avant la v1. Question de Michaël : « à long terme, ce sera une bonne idée de faire un MCP
pour le logiciel Qaama ? ». Réponse : oui, mais en passant d'abord par les App Intents ; il a
demandé de le noter ici.

- **Ce qui s'y prête déjà** : la recette est du JSON versionné (un agent lit, propose ou copie un
  rendu sans toucher aux pixels) ; les commandes sur la sélection sont des valeurs typées
  (`AssetChange` par `LibrarySource.write(_:)`) et les recherches aussi (`LibraryQuery`,
  `LibraryFilters`), presque un outil chacune ; tout est annulable et nommé (`EditActionName`),
  donc ce qu'un agent fait reste dans le menu Édition et, plus tard, dans l'historique daté.
- **Usages envisagés** : chercher et trier (« les photos de Lisbonne sans note »), noter et
  ajouter des mots-clés en lot, proposer des mots-clés à partir d'une vignette, appliquer le
  rendu d'une photo à une série, exporter.
- **Direction : App Intents d'abord.** Une seule déclaration sert Raccourcis, Spotlight, Siri et
  Apple Intelligence, et des traces d'un pont système App Intents → MCP ont été vues dans
  macOS 26.1 (à vérifier sur macOS 27 : s'il existe, le MCP ne coûte presque rien). Un serveur
  MCP à nous seulement si ce pont manque.
- **Pourquoi pas un serveur MCP séparé d'emblée** : l'app est sandboxée et l'accès Photos (TCC)
  lui appartient ; un processus à part devrait parler à l'app ouverte (XPC) ou rouvrir les
  sources sans Photos et un second catalogue en même temps. C'est du contournement.
- **Limites connues** :
  - une API publique fige les formats de la recette, du sidecar et du catalogue, qu'on peut
    casser tant que l'app débute : à n'ouvrir qu'une fois ces formats stables ;
  - confidentialité (GPS, visages, vignettes envoyées à un modèle) : lecture seule d'abord,
    consentement explicite pour écrire.
- **Ordre proposé** :
  - [ ] App Intents en lecture (chercher, décrire une photo, vignette) ;
  - [ ] App Intents qui écrivent (note, drapeau, mots-clés, recette, export), chacun annulable ;
  - [ ] vérifier le pont MCP du système ; sinon, serveur MCP mince au-dessus des mêmes intents.
- **À préserver d'ici là** : aucun comportement qui n'existe que dans une vue ; chaque opération
  est une commande typée dans un paquet, avec son nom d'annulation.

## 6. Outils à installer côté poste

- **Xcode** (en cours) : indispensable. Vérifier ensuite
  `sudo xcode-select -s /Applications/Xcode.app` et accepter la licence.
- **XcodeGen** (`brew install xcodegen`) : génération du projet depuis `project.yml`.
- **xcbeautify** (`brew install xcbeautify`) : sortie de build lisible dans le terminal.
- **swiftformat** ou **swift-format** (`brew install swiftformat`) : formatage.
- **exiftool** (`brew install exiftool`) : vérifier les métadonnées exportées.
- Un petit jeu d'images de test : quelques RAW (idéalement de ton propre appareil),
  des HEIC iPhone avec gain map HDR, des JPEG lourds, un PNG avec transparence.

## 7. Décisions prises (29 octobre 2026)

1. **Nom** : Qaama (« lumière » en kalaallisut, écho à « camera »). Vérifier la
   disponibilité App Store / domaine avant toute publication.
2. **Cible** : **macOS 27 minimum** (décision du 29/10/2026, poste mis à jour en 27.2),
   on suit les dernières avancées d'Apple. Le SDK 27 (livré avec Xcode 27.1) ajoute à PhotoKit la note
   par étoiles (`PHAsset.rating`, `PHAssetChangeRequest.rating`), les mots‑clés
   (`addKeyword`/`removeKeyword`), la légende, et le choix RAW/JPEG de l'original
   (`revertAssetContentToOriginalResourceChoice`), ce qui évite de stocker nous-mêmes
   le tri (notes, mots‑clés) hors de Photos. Core Image 27 ajoute la liste des
   appareils RAW pris en charge et le téléchargement à la demande des décodeurs RAW ;
   Vision 27 une segmentation itérative. Cibles de déploiement passées à 27.0.
3. **Plateforme** : macOS uniquement pour l'instant. Règle de portabilité : les paquets
   cœur (`EditModel`, `RenderEngine`, `LibraryKit`, `ImageIOKit`) n'importent jamais
   AppKit, pour garder un portage iPad possible (seule la couche UI serait à refaire).
4. **Compte développeur** : gratuit, tout en local. Passage au programme payant
   seulement si une fonctionnalité l'exige (iCloud, TestFlight).
5. **RAW** : moteur Apple (`CIRAWFilter`) exclusivement. Appareil de référence :
   Fujifilm X-T30 (fichiers RAF, capteur X-Trans).
6. **Priorité MVP** : la bibliothèque d'abord, avec très vite quelques ajustements
   basiques dans l'éditeur.

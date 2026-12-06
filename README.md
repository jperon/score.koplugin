# Score viewer (scoretk, processus auxiliaire)

Affiche des partitions en gravant chaque page dans un unique tampon gris 8 bits
(`Blitbuffer`, `w × h` octets, 0 = noir), sans SVG, sans PNG et sans cache de
pages. La mise en page tourne dans un **processus musl statique** séparé,
`scoretk-engrave-serve`, gardé vivant tant qu'une partition est ouverte : toute
la mémoire de gravure revient au système quand il s'arrête. Sur Linux (Kobo
Mini : glibc 2.11.1, noyau 2.6.35), le graveur est l'exécutable musl statique
choisi par `uname -m` dans `bin/linux-<arch>/`. Sous Android, le même protocole
est servi dans le fils par `libscoretk_ffi.so` (`lib/<abi>/`), chargé depuis une
copie privée de l'application : `/sdcard` est monté en `noexec` et le seccomp
interdit `memfd_create`.

Formats lus : `.mscz`, `.mscx`, `.musicxml`, `.xml`, `.mxl`, `.mei`, `.abc`,
`.ly`, `.mid`, `.midi`, `.gabc`.

## Architecture

Le plugin parle au serveur par deux tubes (stdin/stdout ; stderr reste dans le
journal KOReader). Protocole en lignes UTF-8 : `version`, `set <clé> <valeur>`,
`open <w> <h> <chemin>`, `parts`, `page <n>`, `measures <n>`, `close`, `quit`.
Une réponse `page` (`ok <octets> <H>`) est suivie de exactement `w × H` octets
bruts, lus directement dans `bb.data` (aucune chaîne Lua de plusieurs Mo) ; `H`
est la hauteur gravée de la page, au moins celle de l'écran. L'ancienne réponse
`ok <octets>` reste acceptée et vaut `H = h`. `SIGPIPE` est ignoré, les
lectures ont un délai maximal (30 s pour `open`, 10 s pour `page`) et le fils
est toujours récolé avec `waitpid`. Si un processus meurt (veille, tube cassé,
timeout), `reopen` relance le serveur et rouvre le même fichier aux mêmes
dimensions ; une requête `page` réessaie une fois automatiquement avant
d'afficher une erreur.

Le moteur fourni est construit depuis la branche `dev` de scoretk au commit
`0730dfe1` (5 décembre 2026) ; la commande `version` répond `0.1.0`, version du
crate `scoretk-engrave-serve`. Depuis la dernière synchronisation du plugin
(29 novembre), le protocole n'a pas changé : seules les commandes déjà
implémentées (`set overlap`, `measures`) et la gravure (paroles, dynamiques,
tempi, marques de reprise) ont évolué côté scoretk.

`set scale <f>` règle la taille des notes (0,07 à 3), `set text <f>` celle de
tous les styles de texte (0,1 à 3, paroles comprises),
`set part <index> <pourcent>` celle d'une partie (10 à 300 % ; 100 retire la
surcharge) et `set parts reset` les efface toutes. Comme `set scale`, ces
valeurs ne changent pas le document déjà ouvert : elles s'appliquent à tout
`open` suivant, ce qui les fait survivre à une veille ou à la mort du moteur.
`parts` exige un document ouvert et répond `ok <n>` puis `n` lignes
`<index>\t<nom>` (index 0-based, nom long sinon abrégé).
`measures <n>` (page 0-based) répond `ok <première> <dernière> <total>` :
ordinaux de mesures 1-based et nombre total de mesures. Un moteur ancien qui
répond `err` est sans conséquence : le visualiseur retombe sur « page / pages »
et sur une barre de progression en pages.
`set overlap <n>` (0 à 8 côté serveur, 0 à 4 dans le dialogue du plugin, défaut 0) répète en haut de chaque page les n derniers systèmes de la précédente (une page à un seul système ne répète rien) ; comme `set scale`, la valeur vaut pour les `open` suivants et survit à une veille ou à la mort du moteur. Un ancien moteur qui répond `err` à cette commande est ignoré et journalisé sans empêcher l'ouverture.

L'option `lyricSize` du graveur (exposée par l'API wasm de scoretk) ne l'est pas
par le protocole du serveur : il n'y a donc pas de réglage séparé pour les
paroles, elles suivent `set text`.

## Utilisation

Dans KOReader : **Outils → Plus d'outils → Score viewer**, ou un tap sur une
partition dans le gestionnaire de fichiers ou l'historique. Le plugin se déclare
fournisseur par défaut de ses extensions (réglage « Ouvrir avec… → Toujours ») ;
les extensions qu'un moteur de KOReader revendique déjà (`.xml`) ne sont
associées qu'au fichier ouvert, pour ne jamais lui voler le format. Tap à
droite / swipe à gauche : page suivante ; tap à gauche / swipe à droite : page
précédente ; swipe vers le haut ou le bas : défilement vertical dans une page
plus haute que l'écran (le décalage est conservé sur les pages suivantes). Un
tap dans la bande du haut ouvre le menu du haut de KOReader ; la touche Back
ferme ce menu s'il est ouvert, sinon la vue.

Le menu du haut est un `TouchMenu` KOReader à onglets d'icônes, comme celui des
autres lecteurs : réglages de la partition à gauche, navigateur de fichiers au
centre (`appbar.filebrowser`, comme dans ReaderMenu) et **menu général de
KOReader à droite** (`appbar.menu`). Ce dernier n'est pas une recopie d'entrées :
le visualiseur reprend l'onglet `main` tel que le construit l'interface qui a
ouvert la partition (`FileManager` ou `ReaderUI`), avec son ordre officiel
(`MenuSorter` et `filemanager_menu_order.lua` / `reader_menu_order.lua`) et les
entrées enregistrées par les plugins via `addToMainMenu`. Historique, favoris,
collections, quitter/redémarrer KOReader et les entrées des autres plugins sont
donc les mêmes que dans le menu général. Ouvrir un livre depuis cet historique
ferme proprement la visionneuse et arrête le moteur, exactement comme
`ReaderUI:showReader` le fait pour un lecteur ; ouvrir une autre partition
remplace la vue courante (`ShowingScore`, l'équivalent de `ShowingReader` pour
les fournisseurs auxiliaires). L'icône navigateur ferme la vue et ouvre le
gestionnaire de fichiers au dossier de la partition. Un appui hors du menu le
ferme sans changer de page.

Le bas de l'écran affiche l'emplacement en mesures (« 12 / 64 »), une fine barre
de progression (remplie selon la dernière mesure de la page) et l'icône de
réglages. Quand la barre est visible, un appui court dessus saute à la mesure
visée (position × total, arrondie à l'entier supérieur) et un appui long masque la bande ;
quand elle est masquée, un appui court la réaffiche et un appui long ouvre les
réglages. L'icône garde son rôle, la visibilité est mémorisée dans
`score_footer_visible`.

Le bouton « Overlap: N » du dialogue de réglages ouvre un SpinWidget de 0 à 4 (défaut 0) : à la validation, le choix est mémorisé (`score_overlap`), la partition est rouverte et la page courante bornée au nouveau nombre de pages.
Chaque page reprend alors en haut les N derniers systèmes de la page précédente — pratique pour les tournes ; une page à un seul système ne répète rien.

Le bouton « Rotate 90° » du dialogue de réglages tourne la vue d'un quart de
tour dans le sens horaire à chaque appui, réouvre la partition aux nouvelles
dimensions et mémorise le mode (`score_rotation`) pour les prochaines
ouvertures ; à la fermeture, KOReader retrouve son mode de rotation initial.

L'icône de réglages (ou un appui long) ouvre la taille des notes et des
textes, mémorisée globalement. Son bouton « Part sizes… » n'apparaît que sur
une partition ouverte : il liste les parties du fichier (« nom — 70 % ») et
permet de régler chacune de 10 à 300 %, ou de tout remettre à 100 %. Ces
tailles sont enregistrées **par fichier** (chemin du score) et appliquées à
chaque ouverture, y compris après une veille.

À la mise en veille, le serveur est arrêté (la RAM est rendue) mais la dernière
page reste affichée ; au réveil, le serveur est relancé, le fichier rouvert aux
mêmes dimensions et la même page redessinée après un court `scheduleIn`. Si la
reprise échoue, un message s'affiche et un tap relance la tentative, la vue
restant ouverte.

Chaque partition ouverte avec succès entre dans l'historique de KOReader
(`frontend/readhistory.lua`), avec l'horodatage courant : elle apparaît dans
**Historique** comme un livre, et la toucher la rouvre dans le lecteur de
partitions (`DocumentRegistry` y résout le fournisseur déclaré par le plugin).
Comme `reader.lua` ouvre le dernier fichier via `ReaderUI`, qui ignore les
fournisseurs auxiliaires, le plugin laisse `lastfile` sur le dernier livre
ordinaire de l'historique : démarrer « sur le dernier document » ne tombe pas
sur « File is not supported ». L'historique s'ouvre aussi depuis l'onglet
général de la visionneuse : toucher un livre y ferme la vue et rend la mémoire
du serveur de gravure.

## Installation et construction

Copier le plugin dans `koreader/plugins/score.koplugin/`. Sur Linux, l'exécutable
musl statique est rangé par architecture :

```
koreader/plugins/score.koplugin/bin/linux-armv7/scoretk-engrave-serve   # Kobo
koreader/plugins/score.koplugin/bin/linux-aarch64/scoretk-engrave-serve
koreader/plugins/score.koplugin/bin/linux-x86_64/scoretk-engrave-serve
koreader/plugins/score.koplugin/bin/linux-i686/scoretk-engrave-serve
```

`tools/install-kobo.sh DEST [SERVER]` prépare ce répertoire (le chemin peut
aussi venir de `SCORETK_ENGRAVE_SERVE_KOBO`) ; rien n'est envoyé à l'appareil.
Pour le développement sur hôte, `SCORETK_ENGRAVE_SERVE` remplace le chemin.

Sous Android, placer les bibliothèques dans `lib/<abi>/libscoretk_ffi.so` avec
`arm64-v8a`, `armeabi-v7a`, `x86` ou `x86_64` (ABI lue depuis `android.abi`,
puis `uname -m`, puis `ffi.arch`). Le père copie la bibliothèque dans le dossier
privé de KOReader avant le `fork`, puis le fils fait `dlopen` + `dlsym` et sert
le protocole sur les tubes hérités avant `_exit`.

Construction depuis le sous-module scoretk (`tools/build-scoretk.sh
kobo|android|all`, exécuté avec `nice -n 19 ionice -c3`) :

```
tools/build-scoretk.sh kobo
# -> bin/linux-armv7/scoretk-engrave-serve
tools/build-scoretk.sh android
# -> lib/arm64-v8a/libscoretk_ffi.so, lib/armeabi-v7a/libscoretk_ffi.so
```

Le script Android du sous-module ne construit pour l'instant que ces deux ABI :
les variantes `x86` et `x86_64` demandent d'étendre
`scoretk/scripts/build-ffi-android.sh` côté scoretk.

Sources MoonScript (`.moon`) et Lua compilé (`.lua`) sont fournis côte à côte.
Chaque module d'exécution a son `.lua.sha256` : le sha256 de son `.moon`, en 64
caractères hexadécimaux sans saut de ligne. `main.lua`, écrit à la main, installe
un chercheur générique en tête de `package.loaders` : pour un nom `a.b`, il teste
`a/b.moon` puis `a/b/init.moon`. Quand le sidecar confirme le `.lua`, il charge
ce dernier ; sinon il compile le `.moon` avec la bibliothèque MoonScript
embarquée (`moonscript.lua` et `moonscript/`, chargée seulement dans ce cas) et
réécrit au mieux le `.lua` et le sidecar. Un `.lua` périmé ou absent ne fait donc
jamais échouer le lancement ; les modules sans `.moon` (dont `_meta.lua`) sont
laissés aux chercheurs suivants. `moonc` n'est nécessaire qu'au développement,
et `lpeg` est fourni par KOReader.

Après avoir modifié un `.moon`, compiler puis rafraîchir les empreintes :

```
moonc score_truc.moon            # ou : moonc -p score_truc.moon > score_truc.lua
tools/refresh-lua.sh             # recompile TOUS les modules d'exécution + sidecars
```

`tools/refresh-lua.sh` traite tous les `.moon` à la racine du plugin, jamais
`test/` ni `tools/` ; les `.lua` et `.lua.sha256` réécrits doivent être commités
avec le `.moon`.

Tests :

```
SCORETK_ENGRAVE_SERVE=/chemin/scoretk-engrave-serve luajit test/score_engine_spec.lua
timeout 30 luajit test/platform_spec.lua   # ABI, arch, copie privée
luajit test/cache_spec.lua      # sidecars et .lua à jour (moonc requis)
test/loader_fallback.sh         # repli dans /tmp, luajit de l'émulateur
test/smoke_emulateur.sh         # émulateur KOReader sous Xvfb uniquement
```

`test/cache_spec.lua` échoue si un sidecar manque ou ne correspond pas, ou si un
`.lua` diffère de `moonc -p`. `test/loader_fallback.sh` modifie un `.moon` dans
une copie jetable sous `/tmp`, vérifie que le module chargé contient la
modification, que le sidecar est réécrit et que MoonScript vient du plugin, pas
d'une installation système.

Le test de fumée vérifie aussi que la partition ouverte entre dans
l'historique de l'émulateur (`history.lua`), puis la rouvre depuis la première
entrée de l'historique ; captures `historique.png` et
`historique_rouverte.png` dans `OUT`. L'étape `mainmenu` touche le haut de
l'écran, vérifie les trois onglets (le dernier étant `appbar.menu`), ouvre
l'onglet général, presse « Historique » d'un vrai clic, puis ouvre un livre de
l'historique : la vue et le moteur doivent disparaître (`topmenu_main_tab.png`,
`topmenu_history_entry.png`, `topmenu_history.png`, `topmenu_book_open.png`).

Les partitions de `samples/` ne servent qu'aux tests (`score_engine_spec.lua`
les grave) et ne sont pas installées sur la liseuse ; `test_breaks_page.musicxml`
vient du corpus scoretk, dérivé de sources MuseScore sous GPL-3.0 (voir
`NOTICE` et `tests/corpus/SOURCES.md` dans scoretk).

## Limites

Gravure encore au stade P6 : notation minimale, pas de zoom ni de recherche ;
les grandes partitions peuvent être lentes à ouvrir. La mémoire reste bornée à
un tampon de page côté KOReader et au document en cours côté serveur.

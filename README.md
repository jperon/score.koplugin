# Score viewer (scoretk / FFI)

Affiche des partitions directement dans un tampon gris 8 bits, sans binaire
externe, sans SVG et sans cache de pages. La bibliothèque Rust
`libscoretk_engrave.so` est appelée par LuaJIT FFI ; une seule page est rendue
à la fois dans un `Blitbuffer` réutilisé (`w × h` octets, 0 = noir).

Formats lus : `.mscz`, `.mscx`, `.musicxml`, `.xml`, `.mxl`, `.mei`, `.abc`,
`.ly`, `.mid`, `.midi`, `.gabc`.

## Utilisation

Dans KOReader : **Outils → Plus d'outils → Score viewer**. Ou ouvrir un fichier
depuis le gestionnaire de fichiers (« Ouvrir avec… »). Tap à droite / swipe à
gauche : page suivante ; tap à gauche / swipe à droite : page précédente ;
tap en haut ou touche Back : fermeture. Sur les appareils à touches physiques,
les touches Précédent/Suivant tournent les pages. L'indicateur « page n / N »
est affiché en bas à droite.

Deux échantillons sont fournis : `samples/ode_to_joy.abc` et
`samples/test_breaks_page.musicxml` (tiré du corpus scoretk, dérivé de sources
MuseScore sous GPL-3.0 ; voir `NOTICE` et `tests/corpus/SOURCES.md` dans
scoretk).

## Installation

Copier le contenu du plugin dans `koreader/plugins/score.koplugin/` puis
placer la bibliothèque **ARM (Kobo)** ici :

```
koreader/plugins/score.koplugin/lib/libscoretk_engrave.so
```

`tools/install-kobo.sh DEST [LIB]` prépare ce répertoire (la bibliothèque peut
aussi être donnée par `SCORETK_ENGRAVE_KOBO_LIB`) ; il n'envoie rien sur
l'appareil. Pour le développement sur hôte, la variable `SCORETK_ENGRAVE_LIB`
remplace le chemin de la bibliothèque.

Construction de la bibliothèque dans le dépôt scoretk :

```
nix build .#engrave-ffi-kobo          # cible Kobo de l'étape P6
```

Si cette cible n'est pas encore présente dans votre révision, construire avec
la chaîne croisée KOReader puis renommer `libscoretk_engrave_ffi.so` en
`libscoretk_engrave.so`. Le nom de fichier `lib/libscoretk_engrave.so` est fixe
côté plugin.

## Limites

Le moteur de gravure de scoretk est encore en phase P6 : la notation affichée
est volontairement minimale (pas de zoom, de recherche ni de surlignage), et
les grandes partitions peuvent prendre du temps à ouvrir. La mémoire reste
bornée à un tampon de page, plus le document en cours ; le document est libéré
à la fermeture.

Sources MoonScript (`.moon`) et Lua compilé (`.lua`) sont fournis côte à côte ;
KOReader charge les `.lua`. Tests :

```
SCORETK_ENGRAVE_LIB=/chemin/libscoretk_engrave_ffi.so luajit test/score_ffi_spec.lua
test/smoke_emulateur.sh          # émulateur KOReader sous Xvfb uniquement
```

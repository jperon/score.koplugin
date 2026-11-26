# ABC score viewer

Preuve de concept : lecture d'un fichier de notation musicale textuelle **ABC**
et affichage de la partition dans KOReader, sans code natif ni compilation.

## Installation

Copier tout le répertoire du plugin dans le dossier `plugins/` de
KOReader :

```sh
cp -r score.koplugin /chemin/vers/koreader/plugins/
```

Puis redémarrer KOReader. Aucun autre fichier du dépôt n'est modifié ;
pour désinstaller, supprimer le répertoire `plugins/score.koplugin/`.

## Autonomie

Le plugin est **autonome** : il possède sa propre arborescence git
(`.git` dans `plugins/score.koplugin/`), son parseur ABC et son moteur de
rendu SVG ne dépendent d'aucun fichier du dépôt KOReader, et il n'écrit
rien hors de son cache. Il peut donc être versionné, copié ou publié
indépendamment de KOReader. À l'exécution, il utilise naturellement les
API frontend de KOReader (menu, visualiseur d'images, stockage), comme
tout plugin.

## Tests

Les tests unitaires sont inclus dans le plugin et se lancent depuis son
répertoire, sans dépendance à la racine du dépôt KOReader :

```sh
cd plugins/score.koplugin
busted test/
```

Analyse statique optionnelle :

```sh
luacheck --std luajit+busted \
    abc_parser.lua svg_renderer.lua main.lua _meta.lua test/score_parser_spec.lua
```

## Activation

Le plugin est un plugin utilisateur placé dans `plugins/score.koplugin/`.
Il est découvert automatiquement au démarrage de KOReader.

1. Lancer KOReader.
2. Menu principal → **Outils** → **Plugins** : vérifier que
   « ABC score viewer » est activé.
3. Le menu **Outils** contient alors **ABC score viewer**.

Pour désinstaller, supprimer le répertoire `plugins/score.koplugin/` ;
aucun autre fichier du dépôt n'est modifié.

## Utilisation

- **Open an ABC file…** : choisir un fichier `.abc` avec l'explorateur.
  Le dernier répertoire utilisé est mémorisé dans un petit fichier de
  réglages interne au plugin (voir « Cache » ci-dessous), et non dans les
  réglages globaux de KOReader.
- **Show bundled example (Ode to Joy)** : ouvrir
  `samples/ode_to_joy.abc`.
- Le visualiseur d'images standard s'ouvre. Quand plusieurs pages sont
  nécessaires, utiliser les boutons du visualiseur ou les touches de
  changement de page (flèches) : il n'y a **pas** de balayage horizontal
  pour changer de page. Le titre du fichier est affiché dans la barre.

## Cache et fichiers écrits

Les pages SVG sont écrites dans `<data dir>/score_cache/`, sous le nom
`score_<hash>_pN.svg`, et le dernier répertoire choisi dans
`<data dir>/score_cache/settings.lua`. Elles sont régénérées quand le
fichier source ou les dimensions de l'écran changent.

Le cache est borné : au plus 64 fichiers, les plus anciens (par date de
modification) étant supprimés silencieusement avant chaque nouvelle
écriture. Seuls les fichiers réguliers de `score_cache/` sont concernés, et
`settings.lua` n'est jamais supprimé.

### Ce que le plugin n'écrit jamais hors de son cache

Le plugin n'écrit **aucun** fichier en dehors de `<data dir>/score_cache/` :
ni dans le répertoire du plugin, ni dans le répertoire du fichier ABC, ni
dans les réglages globaux de KOReader. Il ne modifie pas `G_reader_settings`
et ne crée aucun fichier temporaire ailleurs. Supprimer le répertoire du
plugin (et éventuellement `<data dir>/score_cache/`) suffit à tout retirer.

## Sous-ensemble ABC supporté

- En-têtes `X:`, `T:`, `M:`, `L:`, `K:` (`K:` obligatoire, il termine les
  en-têtes). `L:` par défaut : `1/16` si la mesure est inférieure à `3/4`,
  sinon `1/8`.
- Notes `C D E F G A B` et `c d e f g a b`, octaves avec `'` et `,`.
- Altérations accidentelles `^` (dièse), `_` (bémol), `=` (bécarre).
  Une altération persiste pour la même hauteur jusqu'à la fin de la mesure,
  puis est réinitialisée à la barre suivante, conformément à l'ABC.
  `^^` et `__` sont rendus comme une altération simple (pas de double
  dièse/bémol) ; `=` annule l'altération en cours.
- Durées : défaut `L:`, `2`, `3`, `3/2`, `/`, `//`, `/2`, points de prolongation.
- Silences `z`, `x`, silence de mesure entière `Z`.
- Barres `|`, `||`, `|]`, `|:`, `:|`.
- Triolets `(3…` : marqueur ignoré proprement, les durées ne sont pas
  réduites au tiers.
- Rythme brisé `>` et `<` : appliqué simplement aux deux notes voisines.
- Décorations `!…!`, annotations `"…"`, accords (crochets) : les décorations
  et annotations sont ignorées ; un accord `[…]` produit une erreur explicite.

Non supporté (volontairement, pour cette preuve de concept) :
signatures de clé (les dièses/bémols de l'armure ne sont pas dessinés),
paroles `w:`, portées multiples, accords, liaisons, reprises développées,
chiffrage de mesure, transposition.

## Limites connues

- Rendu monochrome simplifié : clé de sol stylisée en tracés, hampes,
  crochets, altérations et silences dessinés en SVG.
- Pas de texte dans le SVG (compatibilité lunasvg/nanosvg de KOReader).
- Les mesures sont réparties par système selon leur densité ; une mesure
  peut donc changer de système entre deux versions.
- Le rendu est optimisé pour l'écran 600×800 de la Kobo Mini mais utilise
  les dimensions réelles de l'écran.
- Bornes mémoire : fichier ABC limité à 512 Ko, 64 notes maximum par
  mesure et 50 pages maximum par partition. Au-delà, le plugin affiche un
  message de troncature au lieu de générer sans limite ; un fichier trop
  gros ou binaire/non-UTF8 est refusé avec un message explicite.
- Les pages sont rendues et écrites une par une, jamais toutes conservées
  en mémoire ; le visualiseur recharge ensuite chaque SVG depuis le disque.
- Navigation : boutons du visualiseur ou touches de changement de page ;
  pas de balayage horizontal.

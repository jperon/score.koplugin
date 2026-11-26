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

Le plugin est **totalement autonome** : il possède sa propre arborescence
git (`.git` dans `plugins/score.koplugin/`) et ne dépend d'aucun fichier
situé hors de son répertoire. Il peut donc être versionné, copié ou
publié indépendamment de KOReader, sans jamais toucher au dépôt de ce
dernier.

## Tests

Les tests unitaires sont inclus dans le plugin et se lancent depuis son
répertoire, sans dépendance à la racine du dépôt KOReader :

```sh
cd plugins/score.koplugin
busted test/
```

Analyse statique optionnelle :

```sh
luacheck --std luajit+busted --globals G_reader_settings \
    parser.lua renderer.lua main.lua _meta.lua test/score_parser_spec.lua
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
  Le dernier répertoire utilisé est mémorisé dans les réglages KOReader.
- **Show bundled example (Ode to Joy)** : ouvrir
  `samples/ode_to_joy.abc`.
- Le visualiseur d'images standard s'ouvre. Quand plusieurs pages sont
  nécessaires, utiliser les flèches / le balayage horizontal ou les touches
  de changement de page. Le titre du fichier est affiché dans la barre.

Les pages SVG sont écrites dans le cache KOReader :
`<data dir>/score_cache/score_<hash>_pN.svg`. Elles sont régénérées quand
le fichier source ou les dimensions de l'écran changent.

## Sous-ensemble ABC supporté

- En-têtes `X:`, `T:`, `M:`, `L:`, `K:` (`K:` obligatoire, il termine les
  en-têtes). `L:` par défaut : `1/16` si la mesure est inférieure à `3/4`,
  sinon `1/8`.
- Notes `C D E F G A B` et `c d e f g a b`, octaves avec `'` et `,`.
- Altérations accidentelles `^` (dièse), `_` (bémol), `=` (bécarre).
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

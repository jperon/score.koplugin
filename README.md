# Score viewer

Lecture de fichiers de notation musicale dans KOReader et affichage de la
partition en pleine page sur l'écran e-ink.

Deux moteurs, sélectionnables dans le menu :

| Moteur | Entrées | Sortie | Dépendances |
|---|---|---|---|
| **Verovio** (binaire natif) | `.abc`, `.xml`, `.musicxml`, `.mei` | SVG (une page d'écran par page) | binaire Verovio + ses ressources |
| **Lua pur** (repli intégré) | `.abc` uniquement | SVG | aucune |

Le moteur Verovio est utilisé dès que son binaire est installé ; le moteur Lua
reste le repli automatique quand le binaire est absent, échoue ou dépasse son
délai. C'est aussi le seul moteur fonctionnel pour comparer les rendus sur
l'appareil.

## Installation du plugin

Copier tout le répertoire du plugin dans le dossier `plugins/` de KOReader :

```sh
cp -r score.koplugin /chemin/vers/koreader/plugins/
```

Puis redémarrer KOReader. Aucun autre fichier du dépôt n'est modifié ; pour
désinstaller, supprimer le répertoire `plugins/score.koplugin/`.

## Installation du moteur Verovio (facultative)

Le plugin ne contient **aucun binaire compilé** : il faut compiler Verovio une
fois et déposer le résultat dans `plugins/score.koplugin/bin/`. La compilation
est décrite dans [`tools/README.md`](tools/README.md).

Emplacements reconnus, par ordre de préférence :

| Fichier | Rôle |
|---|---|
| `bin/verovio-arm` | binaire ARM (Kobo, `ffi.arch == "arm"`) |
| `bin/verovio` | binaire hôte (poste de développement) |

Le binaire est testé au premier démarrage du plugin (`verovio -v`) : un binaire
compilé pour une autre architecture, ou dont une bibliothèque partagée manque,
est ignoré et le plugin repasse en mode Lua (aucun plantage).

Les ressources (fonts, feuilles de style) doivent être présentes dans l'un de
ces répertoires, relatif au plugin :

| Répertoire | Taille | Contenu |
|---|---|---|
| `vendor/verovio/data/` | ~12 Mo | arborescence complète du sous-module |
| `verovio-data/` | ~6,5 Mo | sous-ensemble suffisant (voir ci-dessous) |
| `bin/verovio-data/` | ~6,5 Mo | idem, au même niveau que le binaire |

Sous-ensemble de ressources suffisant pour une Kobo Mini (6,5 Mo, vérifié :
rendu identique à l'arborescence complète) :

```sh
mkdir -p verovio-data
cp -r vendor/verovio/data/Bravura* \
      vendor/verovio/data/Leipzig* \
      vendor/verovio/data/text \
      vendor/verovio/data/tuning-glyphnames.json \
      verovio-data/
```

`Bravura` **et** `Leipzig` sont tous deux nécessaires : Verovio charge Bravura
au démarrage et Leipzig comme fonte par défaut ; si l'une des deux manque, il
refuse de charger quoi que ce soit.

Coût total sur l'appareil : **2,5 Mo** (binaire ARM stripé) **+ 6,5 Mo** de
ressources (ou 12 Mo avec l'arborescence complète).

Le binaire s'exécute par `fork`/`exec` depuis KOReader, sans shell : aucun
fichier de configuration système n'est lu ou écrit.

## Activation et menu

Le plugin est un plugin utilisateur placé dans `plugins/score.koplugin/`.
Il est découvert automatiquement au démarrage de KOReader.

1. Lancer KOReader.
2. Menu principal → **Outils** → **Plugins** : vérifier que
   « Score viewer » est activé.
3. Le menu **Outils** contient alors **Score viewer**, avec :
   - **Open a score file…** : choisir un fichier `.abc`, `.xml`,
     `.musicxml` ou `.mei` avec l'explorateur. Le dernier répertoire utilisé
     est mémorisé dans le fichier de réglages interne au plugin (voir
     « Cache »), et non dans les réglages globaux de KOReader.
   - **Show bundled example (Ode to Joy)** : ouvrir
     `samples/ode_to_joy.abc`.
   - **Render engine: Verovio / Lua** : forcer l'un ou l'autre moteur, ce qui
     permet de comparer les deux rendus sur la Kobo. L'entrée Verovio est
     grisée quand le binaire n'est pas installé.
   - **Layout (Verovio)** : régler la mise en page produite par Verovio (voir
     ci-dessous).
4. Le visualiseur d'images standard s'ouvre. Quand plusieurs pages sont
   nécessaires, utiliser les boutons du visualiseur ou les touches de
   changement de page (flèches) : il n'y a **pas** de balayage horizontal pour
   changer de page.

Le choix du moteur est enregistré dans `<data dir>/score_cache/settings.lua`
(clé `use_verovio`). En l'absence de cette clé, Verovio est choisi s'il est
installé, sinon le moteur Lua.

## Réglages de mise en page (Verovio)

Le sous-menu **Layout (Verovio)** propose six réglages appliqués uniquement au
moteur Verovio (le moteur Lua les ignore). Les valeurs sont en unités MEI,
passées à Verovio comme options de ligne de commande, bornées puis arrondies à
l'entier le plus proche :

| Réglage | Option Verovio | Défaut | Plage |
|---|---|---:|---|
| Staff spacing | `--spacing-staff` | 12 | 0–48 |
| System spacing | `--spacing-system` | 4 | 0–48 |
| Page margin: top | `--page-margin-top` | 50 | 0–500 |
| Page margin: bottom | `--page-margin-bottom` | 50 | 0–500 |
| Page margin: left | `--page-margin-left` | 50 | 0–500 |
| Page margin: right | `--page-margin-right` | 50 | 0–500 |

Chaque valeur se règle avec le widget numérique, le menu restant ouvert, et le
libellé de l'entrée affiche la valeur courante. Les réglages sont enregistrés
dans `<data dir>/score_cache/settings.lua` (clé `layout`), dans le même fichier
que `use_verovio`. Une clé absente reprend le défaut Verovio ; **Reset layout to
defaults** efface la clé `layout`. Les valeurs font partie du nom du cache :
modifier un réglage force un nouveau rendu au prochain affichage.

## Formats et moteurs

- **`.abc`** : les deux moteurs. Verovio engrave la notation complète (accords,
  liaisons, paroles, plusieurs voix…) ; le moteur Lua ne couvre que le
  sous-ensemble décrit plus bas.
- **`.xml` / `.musicxml`** : Verovio uniquement (MusicXML en entrée ; Verovio
  ne sait pas *exporter* du MusicXML).
- **`.mei`** : Verovio uniquement.

Un fichier dont l'extension n'est pas reconnue est refusé avec un message
explicite. Choisir le moteur Lua pour un fichier non-ABC affiche également un
message expliquant qu'il faut installer Verovio.

Page produite : le SVG fait exactement la taille de l'écran (600×800 sur la
Kobo Mini), avec `--scale 70` (espace de portée ≈ 5 px) et sans en-tête ni
pied de page.

## Robustesse

- **Délai maximal** : le processus Verovio est tué au bout de 60 s
  (`Verovio.DEFAULT_TIMEOUT`) et un `InfoMessage` l'annonce. Le groupe de
  processus entier est tué, pas seulement le lanceur.
- **Code de sortie non nul** : message explicite (`Verovio failed (exit code
  N)`), puis repli sur le moteur Lua si le fichier est un ABC. Si des pages ont
  été produites malgré tout, elles sont affichées avec un avertissement.
- **Binaire absent** et fichier ABC : rendu Lua, avec un avertissement
  silencieux mais visible au-dessus du visualiseur indiquant que Verovio n'est
  pas installé.
- **Fichier trop gros** : refus avant tout lancement au-delà de 256 Ko
  (`Verovio.MAX_INPUT_SIZE`) ; voir « Budget mémoire » ci-dessous pour la
  mesure qui justifie ce plafond. `/tmp/Minuit.xml` (1,7 Mo) est refusé avec un
  message donnant sa taille et la limite.
- **Budget mémoire** : le binaire est lancé sous `setrlimit(RLIMIT_AS)` posé
  par FFI dans l'enfant, avant `exec` (`Verovio.MEMORY_LIMIT_KB`, 96 Mo). Un
  Verovio trop gourmand meurt donc sur sa propre allocation (SIGSEGV/ENOMEM,
  code 134/139) au lieu de déclencher l'OOM-killer du noyau qui emportait
  KOReader. Le plafond est posé sans shell, jamais par `ulimit`.
- **Espace libre** : au moins 4 Mo (`Verovio.MIN_FREE_BYTES`) doivent être
  disponibles dans `score_cache/` **et** dans `/tmp` avant le lancement.
- **Un seul rendu à la fois** : un verrou `score_cache/render.lock` (PID +
  horodatage) refuse un second rendu avec un message explicite. Un verrou dont
  le PID est mort ou vieux de plus de 600 s est considéré comme périmé et
  remplacé ; il est libéré sur tous les chemins (succès, erreur, délai,
  SIGSEGV).
- **Plafonds** : au plus 50 pages affichées par partition et au plus 64
  fichiers dans le cache (voir ci-dessous). Verovio n'offre pas d'option de
  nombre de pages : le pont surveille les fichiers produits à chaque attente
  (100 ms) et tue le processus dès que la 51e page apparaît, au lieu de le
  laisser écrire les 500 pages d'une partition longue.
- **Pipe de statut** : le descripteur de lecture est fermé et l'enfant
  `waitpid` sur tous les chemins (lecture normale, délai, dépassement de
  pages, erreur). Un `read_fd` fui faisait tourner KOReader à vide et
  produisait des milliers de `Broken pipe` dans le journal.
- **Fichiers temporaires** : la copie du fichier d'entrée dans le cache et les
  SVG bruts de Verovio sont renommés/supprimés en fin de rendu ; en cas
  d'échec, de délai dépassé ou de SIGSEGV, les SVG bruts déjà écrits sont
  supprimés et seuls les SVG renommés du cache subsistent, soumis à la purge.
  Le nettoyage de la copie d'entrée est fait après l'attente, quel que soit le
  résultat.
- **Non bloquant** : l'attente du processus se fait dans une coroutine qui rend
  la main à l'UI (`UIManager:scheduleIn`), l'interface reste donc réactive ;
  un message « Rendering score with Verovio… » n'apparaît que si le rendu dure
  plus d'une seconde.

### Budget mémoire : pourquoi le plugin échoue avant la liseuse

Kobo Mini : **249 Mo de RAM, sans swap**. Deux incidents successifs ont montré
qu'un rendu Verovio non borné tue l'appareil :

- `/tmp/Minuit.xml` (MusicXML 4.0, 1,7 Mo) produit **88 pages** (5,6 Mo de
  SVG) ; deux `verovio-arm` ont consommé **122 + 69 Mo** de RSS, `available`
  est tombé à 0 et le noyau a envoyé SIGKILL, KOReader compris.
- Sur la machine de développement, le même rendu complet (`-a`) plafonne à
  **190 Mo de RSS** (17 s). Le budget ne tient donc pas sur 249 Mo.

Mesures de RSS crête sur la machine de développement (binaire hôte) :

| Entrée | Taille | Pages | RSS crête `-a` |
|---|---:|---:|---:|
| `ode_to_joy.abc` | 218 o | 2 | 13 Mo |
| MusicXML, 2 mesures | 40 Ko | 2 | 17 Mo |
| MusicXML, 10 mesures | 168 Ko | 10 | 33 Mo |
| MusicXML, 20 mesures | 401 Ko | 20 | 54 Mo |
| MusicXML, 40 mesures | 777 Ko | 40 | 93 Mo |
| `Minuit.xml` | 1,7 Mo | 88 | 190 Mo |

Le RSS croît d'environ 0,1 Mo par Ko d'entrée : **256 Ko** d'entrée plafonnent
vers 40 Mo de RSS. C'est le plafond d'entrée retenu (nettement sous 512 Ko), et
il rend `Minuit.xml` impossible à lancer.

Le rendu page par page (`-p N`, alias de `--page N`) a été mesuré : il ne
réduit **pas** la mémoire, car Verovio analyse et met en page tout le document
avant de n'écrire qu'une page. RSS crête par page sur `Minuit.xml` : 190 Mo
pour les pages 1, 2, 44, 87 et 88, soit exactement le niveau de `-a`. Il coûte
en revanche 88 ré-analyses (4,5 à 17 s chacune, plus de dix minutes au total),
contre 17 s pour `-a`. `-a` est donc conservé, et c'est le plafond
`RLIMIT_AS` qui borne la consommation.

Plafond retenu : **96 Mo** d'espace d'adressage. À 256 Ko d'entrée, le pire cas
mesuré demande 57 Mo d'adressage (fichier de 401 Ko) ; 96 Mo laisse une marge
confortable au binaire ARM tout en réservant ~150 Mo à KOReader et au système.
Vérifié : le binaire hôte lancé sous `RLIMIT_AS` de 96 Mo sur `Minuit.xml`
meurt de lui-même (code 134, aucune page), sans jamais atteindre l'OOM-killer.

Un fichier inattendu plus gros ou plus gourmand ne peut donc plus tuer
l'appareil : il est refusé avant lancement (taille, espace libre), ou Verovio
est tué par sa propre limite mémoire.

## Cache et fichiers écrits

Les pages SVG sont écrites dans `<data dir>/score_cache/` sous la forme
`score_<hash>_p<N>.svg`, et les réglages dans
`<data dir>/score_cache/settings.lua`. Le `<hash>` inclut le nom du fichier, sa
date de modification, sa taille, les dimensions de l'écran, le moteur et les
réglages de mise en page Verovio : les pages sont régénérées quand l'un de ces
éléments change, et les pages d'un moteur ne sont jamais réutilisées par
l'autre.

Le cache est borné : au plus 64 fichiers, les plus anciens (par date de
modification) étant supprimés silencieusement avant chaque nouvelle écriture,
puis une seconde fois après le rendu. Seuls les fichiers réguliers de
`score_cache/` sont concernés, et `settings.lua` n'est jamais supprimé. Les
SVG produits par Verovio suivent exactement la même règle que ceux du moteur
Lua, puisqu'ils sont renommés au même schéma avant d'être affichés.

Un rendu réussi écrit un marqueur `score_<hash>_ok`. Ouvrir deux fois le même
fichier (même taille, même date, même écran) sert les pages du cache sans
relancer Verovio ; un jeu de pages sans marqueur (crash, renommage interrompu)
n'est jamais réutilisé.

### Ce que le plugin n'écrit jamais hors de son cache

Le plugin n'écrit **aucun** fichier en dehors de `<data dir>/score_cache/` :
ni dans le répertoire du plugin, ni dans le répertoire du fichier de
partition, ni dans les réglages globaux de KOReader. Il ne modifie pas
`G_reader_settings` et ne crée aucun fichier temporaire ailleurs. Supprimer le
répertoire du plugin (et éventuellement `<data dir>/score_cache/`) suffit à
tout retirer.

## Sous-ensemble ABC du moteur Lua (repli)

Utilisé uniquement quand Verovio est absent, échoue ou est forcé sur « Lua ».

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

### Limites explicites du repli Lua

Non supporté (volontairement, preuve de concept mono-portée) :

- signatures de clé : les dièses/bémols de l'armure ne sont **pas** dessinés ;
- paroles `w:` ;
- portées multiples et polyphonie ;
- accords (erreur explicite), liaisons, reprises développées ;
- chiffrage de mesure, transposition, ornements, nuances, tempo ;
- mesures irrégulières/pickup, armures changeantes ;
- triolets : le marqueur est ignoré, les durées ne sont pas ajustées ;
- rythme brisé approximatif ;
- aucune sortie MusicXML ni MEI : le repli ne lit que l'ABC.

Pour tous ces cas, le moteur Verovio est nécessaire.

## Tester dans l'émulateur puis déployer sur Kobo

Séquence complète, depuis `plugins/score.koplugin/` :

```sh
# 1. Binaire hôte (x86_64, utilisé par l'émulateur), produit dans bin/verovio
git submodule update --init --depth 1 vendor/verovio
nix-shell -p cmake ninja gcc file --run ./tools/build-verovio.sh
./bin/verovio --version

# 2. Lancer KOReader depuis la racine du dépôt KOReader
cd /chemin/vers/koreader
./kodev run

# 3. Dans KOReader : Outils → Score viewer → Open a score file…
#    - ouvrir un .abc (ou « Show bundled example »)
#    - ouvrir un .musicxml ou .xml
#    - vérifier les pages, le changement de page et le repli Lua
#      (menu « Render engine: Lua / Verovio »)

# 4. Construire le répertoire de déploiement autonome (jamais dans le dépôt)
cd plugins/score.koplugin
tools/install-kobo.sh /tmp/score-kobo
#    ou sans argument : un répertoire temporaire est créé et affiché

# 5. Copier sur l'appareil, puis redémarrer KOReader
rsync -a /tmp/score-kobo/ /media/kobo/koreader/plugins/score.koplugin/
```

Tailles mesurées :

| Élément | Taille |
|---|---|
| `bin/verovio` (hôte, stripé) | 8,2 Mo |
| `bin/verovio-arm` (Kobo, stripé) | 2,5 Mo |
| `verovio-data/` (sous-ensemble minimal) | 6,5 Mo |
| Répertoire de déploiement complet | 9,0 Mo |

Rappel : `bin/`, `build-host/` et `build-arm/` sont **gitignorés**. Les
binaires ne sont jamais versionnés ; `tools/build-verovio.sh` les reconstruit,
`tools/install-kobo.sh` assemble le tout. Le script échoue si
`bin/verovio-arm` ou une ressource requise manque, et le sous-ensemble copié
est `Bravura*`, `Leipzig*`, `text/` et `tuning-glyphnames.json`.

## Tests

Les tests unitaires sont inclus dans le plugin et se lancent depuis son
répertoire, sans dépendance à la racine du dépôt KOReader ni binaire Verovio
(les accès processus/fichiers/heure du pont Verovio sont injectés et simulés) :

```sh
cd plugins/score.koplugin
busted test/
```

Analyse statique optionnelle :

```sh
luacheck --std luajit+busted \
    abc_parser.lua svg_renderer.lua verovio.lua main.lua _meta.lua test/
```


## Limites connues

- Rendu monochrome. Le SVG produit par Verovio utilise des `<defs>`, des
  glyphes `<g>` référencés par `<use xlink:href="#…">`, des `class=` et une
  feuille `<style>` interne ; il a été rendu sans erreur par LunaSVG de
  KOReader (600×801, 32 728 pixels non blancs) comme par NanoSVG. Le rendu
  réel sur la Kobo Mini reste à confirmer visuellement.
- Verovio 6.4.1 plante (SIGSEGV) sur une entrée ABC invalide ; le plugin le
  signale (`exit code 139`) et repasse au moteur Lua, qui affiche alors une
  erreur de syntaxe claire. La copie d'entrée et les SVG bruts sont supprimés
  dans tous les cas, y compris après un délai dépassé.
- Le moteur Lua reste optimisé pour l'écran 600×800 de la Kobo Mini mais
  utilise les dimensions réelles de l'écran ; bornes mémoire du moteur Lua :
  fichier ABC limité à 512 Ko, 64 notes maximum par mesure et 50 pages maximum
  par partition.
- Le rendu Verovio est plus gourmand que le rendu Lua : compter plusieurs
  secondes par partition sur une Kobo Mini, et un message d'attente si le rendu
  dépasse une seconde.

# Outils de build Verovio pour le plugin Score

Le plugin embarque [Verovio](https://github.com/rism-digital/verovio) comme
sous-module (`vendor/verovio`, tag `version-6.4.1`) pour produire des SVG de
partitions. Verovio est compilé séparément : les binaires ne sont **jamais**
committés (`bin/`, `build-host/`, `build-arm/` sont gitignorés).

Prérequis : `git`, `cmake` (>= 3.15), un générateur (`ninja` ou `make`), un
compilateur C++20. Sur NixOS, `cmake`/`ninja` ne sont pas dans le profil
système : passer par `nix-shell -p cmake ninja gcc`.

## Build hôte (validation rapide, x86_64)

```sh
cd plugins/score.koplugin
git submodule update --init --depth 1 vendor/verovio
nix-shell -p cmake ninja gcc --run ./tools/build-verovio.sh
./bin/verovio --version
./bin/verovio -r vendor/verovio/data samples/ode_to_joy.abc \
    -f abc -t svg -o /tmp/ode.svg
```

Le binaire hôte est écrit dans `bin/verovio` (stripé), exactement le nom
cherché par `verovio.lua` pour une architecture non-ARM. `build-host/` ne
contient que les objets intermédiaires.

`-r vendor/verovio/data` est obligatoire : sans lui Verovio cherche ses fonts
et feuilles de style dans `/usr/local/share/verovio` et échoue.

## Build croisé ARM (Kobo Mini, ARMv7 hard-float)

La toolchain utilisée est celle de KOReader/koxtoolchain
(`arm-kobo-linux-gnueabihf`, gcc 14.4.0, glibc cible 2.15) :

```sh
TC=$HOME/programmes/liseuse/koxtoolchain/x-tools/arm-kobo-linux-gnueabihf
ARCH=arm \
  CC=$TC/bin/arm-kobo-linux-gnueabihf-gcc \
  CXX=$TC/bin/arm-kobo-linux-gnueabihf-g++ \
  SYSROOT=$TC/arm-kobo-linux-gnueabihf/sysroot \
  nix-shell -p cmake ninja gcc file --run ./tools/build-verovio.sh
```

Sortie : `bin/verovio-arm` (ELF 32-bit ARM EABI5, `libstdc++`/`libgcc`
liés statiquement, seules `libc.so.6` et `libm.so.6` restent dynamiques,
symboles GLIBC ≤ 2.4).

Variables reconnues : `ARCH`, `CC`, `CXX`, `SYSROOT`, `JOBS`, `OUT`,
`BUILD_DIR`, `VENDOR`, `STRIP_BIN`.

## Variante musl statique (Nix)

`tools/build-verovio-nix.sh` rejoue une recette validée sous Nix, sans
koxtoolchain : build hôte x86_64 et build ARMv7 hard-float **statique musl**.
Il est autonome (aucun fichier sous `/tmp`) et n'écrit que dans `build-nix/`
(gitignoré) et `bin/` (gitignoré). `vendor/verovio` n'est que lu : les sources
sont copiées dans `build-nix/verovio-src` avant le build.

```sh
nix-shell -p cmake ninja --run ./tools/build-verovio-nix.sh arm
./tools/build-verovio-nix.sh --dry-run arm   # évalue le .drv, ne compile pas
```

Sorties par défaut, qui n'écrasent **jamais** `bin/verovio` ni
`bin/verovio-arm` :

* `bin/verovio-nix-host` — hôte x86_64, pour contrôler la recette ;
* `bin/verovio-arm-static` — ARMv7 HF musl, entièrement statique.

`OUT=/chemin/absolu` remplace le chemin de sortie (`host` ou `arm` seulement).
Le script échoue explicitement si `nix`, `cmake` ou `ninja` manquent. Il est
idempotent : les sources sont recopiées hors du gitlink, l'expression Nix est
générée sans chemin absolu et `builtins.path` filtre `.git`/`build-*`, donc le
hash de dérivation reste stable d'une exécution à l'autre (vérifié par deux
`--dry-run`) et `nix build` réutilise le store au lieu de recompiler.

### Les deux variantes ARM

| Binaire | Taille | Liaison | Quand le choisir |
|---|---|---|---|
| `bin/verovio-arm` (défaut) | 2,5 Mo | glibc dynamique (`libc.so.6`, `libm.so.6`), GLIBC ≤ 2.4 | toujours, sauf raison contraire |
| `bin/verovio-arm-static` | 8,0 Mo (10 149 400 o non strippé) | 0 `NEEDED`, 0 `GLIBC_` | firmware Kobo au glibc < 2.15, ou doute sur l'image système |

Le binaire glibc est plus petit et c'est celui qui est testé par défaut. Le
statique ne dépend d'aucune bibliothèque : il est le choix sûr si le firmware
n'a pas le glibc attendu (critère : glibc < 2.15) ou si l'image système est
incertaine. Il est environ trois fois plus gros sur la carte SD.

La variante statique n'est **pas** sélectionnée automatiquement. Pour la
préférer, ajouter dans `<data>/score_cache/settings.lua` :

```lua
use_static_verovio = true,
```

Absent ou `false` (défaut) : `bin/verovio-arm` reste utilisé. La détection est
faite une fois par session, un redémarrage de KOReader est donc nécessaire.
Le fichier doit s'appeler exactement `bin/verovio-arm-static`.

### Pièges contournés par le script

* nixpkgs épinglé (`/nix/store/s9ai2k29…-source`) : `github:NixOS/nixpkgs`
échoue hors ligne.
* `pkgs.pkgsCross.armv7l-hf-multiplatform.pkgsStatic` : son cmake 4.1.6 casse
au bootstrap (`Unknown argument --disable-shared`) → cmake/ninja **natifs** en
`nativeBuildInputs`.
* Le hook cmake de nixpkgs n'injecte pas `CMAKE_SYSTEM_NAME`/processeur →
toolchain CMake explicite (`CMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY`,
`-static`).
* `editortoolkit_cmn.cpp:730` (`return NULL` dans une fonction `bool`) est
rejeté par gcc musl-static → `-fpermissive` (sans effet sur la sortie).
* Vérification finale : le script lance `readelf` sur le binaire ARM et échoue
si un `NEEDED` ou un symbole `GLIBC_` apparaît.

Les binaires ne sont **pas versionnés** (`bin/` est gitignoré) : chaque
utilisateur construit ceux dont il a besoin.

## Déploiement Kobo autonome

`tools/install-kobo.sh [DEST]` assemble un répertoire prêt à copier sur
l'appareil : fichiers `*.lua`, `bin/verovio-arm` et le sous-ensemble de
ressources sous `verovio-data/` (chemin reconnu par `verovio.lua`). `DEST`
vaut par défaut un répertoire temporaire sous `/tmp` ; un chemin situé dans le
dépôt est refusé. Le script échoue explicitement si le binaire ARM ou une
ressource requise manque, puis revérifie l'arborescence produite.

```sh
tools/install-kobo.sh /tmp/score-kobo
rsync -a /tmp/score-kobo/ /media/kobo/koreader/plugins/score.koplugin/
```

Tailles mesurées : binaire ARM 2,5 Mo, ressources minimales 6,5 Mo,
déploiement complet 9,0 Mo (binaire hôte 8,2 Mo, non déployé).

## Options CMake retenues

| Option | Valeur | Raison |
|---|---|---|
| `NO_DARMS_SUPPORT` | ON | notation DARMS inutile (entrée ABC) |
| `NO_PAE_SUPPORT` | ON | Plaine & Easie inutile |
| `NO_GABC_SUPPORT` | ON | chant grégorien inutile |
| `NO_HUMDRUM_SUPPORT` | ON | Humdrum inutile |
| `NO_MXL_SUPPORT` | ON | MusicXML compressé (.mxl) inutile, évite l'inflate |
| `NO_RUNTIME` | ON | pas de dépendance horloge temps réel |
| `MUSICXML_DEFAULT_HUMDRUM` | OFF | pas de conversion implicite |
| `BUILD_AS_LIBRARY` | OFF | outil en ligne de commande seulement |
| `NO_EDIT_SUPPORT` | **OFF** | Verovio 6.4.1 ne compile pas avec (sources éditeur encore compilées mais en-têtes amputés) |

Formats conservés : MEI (natif), MusicXML, ABC ; sortie SVG. Verovio ne sait
pas *exporter* du MusicXML (`-t musicxml` → « Output format not supported »),
il ne sait que le lire.

## Vérification du binaire

```sh
file bin/verovio-arm
$TC/bin/arm-kobo-linux-gnueabihf-readelf -d bin/verovio-arm | grep NEEDED
$TC/bin/arm-kobo-linux-gnueabihf-readelf -V bin/verovio-arm | grep -oE 'GLIBC_[0-9.]+' | sort -uV
```

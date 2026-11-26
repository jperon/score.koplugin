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

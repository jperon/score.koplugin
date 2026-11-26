local _ = require("gettext")
return {
    fullname = _("Score viewer"),
    description = _([[Reads ABC, MusicXML and MEI scores and displays them as SVG pages. Uses the bundled Verovio binary when installed, with a built-in pure Lua ABC renderer as fallback.]]),
}

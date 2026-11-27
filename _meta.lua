local _ = require("gettext")
return {
    fullname = _("Score viewer"),
    description = _([[Reads scores with scoretk (ABC, MusicXML, MEI, MuseScore and more) and engraves them directly into a grey page buffer via LuaJIT FFI.]]),
}

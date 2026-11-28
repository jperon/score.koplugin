-- Persistent note/text size percentages, stored in G_reader_settings.
--
-- Values are integers in [MIN, MAX], in percent of the scoretk default size.

NOTE_KEY = "score_note_scale"
TEXT_KEY = "score_text_scale"
MIN = 50
MAX = 300
STEP = 10
DEFAULT = 100

clamp = (value) ->
  value = tonumber value
  return DEFAULT unless value
  value = math.floor value
  math.max MIN, math.min MAX, value

local ^  -- forward declare M for the accessors below

M = {
  :NOTE_KEY, :TEXT_KEY, :MIN, :MAX, :STEP, :DEFAULT

  get: (key) -> clamp G_reader_settings\readSetting key
  get_note: -> M.get NOTE_KEY
  get_text: -> M.get TEXT_KEY

  save: (key, value) ->
    value = clamp value
    G_reader_settings\saveSetting key, value
    value

  note_factor: -> M.get_note! / 100
  text_factor: -> M.get_text! / 100
}

return M

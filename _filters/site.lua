--[[
  site.lua — the engine of the website.

  Every content file (artwork, event, lab project, library category, CV,
  home) only holds data: a block of fields at the top and, optionally,
  a free text below. This filter reads those fields and builds the page:

    * the left column (site title + contextual navigation);
    * the right column, with the layout of each type of page;
    * the automatic links between pages:
        - events list the artworks shown  -> artworks get "Exhibited at"
        - artworks list the Lab tools used -> Lab projects get "Used in"
        - the CV can build "Exhibitions" from the events by itself.

  You normally never need to edit this file: content is edited from the
  admin panel (/admin) or directly in the .md files.
]]

local stringify = pandoc.utils.stringify

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

local MONTHS = { "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December" }

local function trim(s)
  local r = (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
  return r
end

local function str(v)
  if v == nil then return "" end
  if type(v) == "string" then return trim(v) end
  if type(v) == "boolean" then return tostring(v) end
  return trim(stringify(v))
end

local function truthy(v)
  if v == nil then return false end
  if type(v) == "boolean" then return v end
  local s = str(v):lower()
  return s == "true" or s == "yes"
end

local function list(v)
  if v == nil then return {} end
  if pandoc.utils.type(v) == "List" or (type(v) == "table" and v[1] ~= nil and v.t == nil) then
    return v
  end
  if str(v) == "" then return {} end
  return { v }
end

local function strings(v)
  local out = {}
  for _, x in ipairs(list(v)) do
    local s = str(x)
    if s ~= "" then out[#out + 1] = s end
  end
  return out
end

local function esc(s)
  local r = s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;")
  return r
end

local function join_and(items)
  if #items == 0 then return "" end
  if #items == 1 then return items[1] end
  return table.concat(items, ", ", 1, #items - 1) .. " and " .. items[#items]
end

local function parse_date(s)
  s = str(s)
  local y, m, d = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
  if y then return { y = tonumber(y), m = tonumber(m), d = tonumber(d) } end
  y = s:match("^(%d%d%d%d)")
  if y then return { y = tonumber(y) } end
  return nil
end

-- "26–28 September 2025", "26 April – 3 May 2024", "17 May 2026"
-- Dates written the way an instrument would log them, year first:
--   2026.05.17          one day
--   2025.09.26–28       same month
--   2024.04.26–05.03    same year
--   2025.12.30–2026.01.02
--   2024                only the year is known
local function format_dates(meta)
  local a, b = parse_date(meta.date_start), parse_date(meta.date_end)
  if not a then return str(meta.year) end
  local function two(n) return string.format("%02d", n) end
  local function full(x)
    if not x.m then return tostring(x.y) end
    if not x.d then return x.y .. "." .. two(x.m) end
    return x.y .. "." .. two(x.m) .. "." .. two(x.d)
  end
  if not b or (b.y == a.y and b.m == a.m and b.d == a.d) then return full(a) end
  if a.d and b.d and a.y == b.y and a.m == b.m then return full(a) .. "–" .. two(b.d) end
  if a.d and b.d and a.y == b.y then return full(a) .. "–" .. two(b.m) .. "." .. two(b.d) end
  return full(a) .. "–" .. full(b)
end

local function event_year(meta)
  local y = tonumber(str(meta.year))
  if y then return y end
  local d = parse_date(meta.date_start)
  return d and d.y or nil
end

-- Number used to order events (most recent first). When only the year
-- is known, the event is placed at the start of that year.
local function sort_key_date(meta)
  local d = parse_date(meta.date_start)
  if not d then
    local y = event_year(meta)
    return y and y * 10000 or 0
  end
  return d.y * 10000 + (d.m or 0) * 100 + (d.d or 0)
end

---------------------------------------------------------------------------
-- Project paths
---------------------------------------------------------------------------

local PROJECT = (quarto.project and quarto.project.directory) or pandoc.system.get_working_directory()

local function rel_input()
  local f = quarto.doc.input_file or ""
  local p = PROJECT:gsub("\\", "/"):gsub("/$", "")
  f = f:gsub("\\", "/")
  if f:sub(1, #p + 1) == p .. "/" then f = f:sub(#p + 2) end
  return f
end

local INPUT = rel_input()                          -- e.g. "artworks/kaparo.md"
local FOLDER = INPUT:match("^([^/]+)/") or ""      -- e.g. "artworks"
local SLUG = INPUT:match("([^/]+)%.q?md$") or ""   -- e.g. "kaparo"
local _, DEPTH = INPUT:gsub("/", "")
local ROOT = string.rep("../", DEPTH)              -- relative path to site root

-- "/images/x.webp" -> "../images/x.webp" (works locally and online)
local function url(path)
  path = str(path)
  if path:match("^%a[%w+.-]*:") or path:match("^#") or path:match("^//") then return path end
  if path:sub(1, 1) == "/" then return ROOT .. path:sub(2) end
  return path
end

local function show_drafts()
  local prof = os.getenv("QUARTO_PROFILE") or ""
  if prof:match("preview") then return true end
  if quarto.project and quarto.project.profile then
    for _, p in ipairs(quarto.project.profile) do
      if p == "preview" then return true end
    end
  end
  return false
end
local DRAFTS = show_drafts()

---------------------------------------------------------------------------
-- Reading the other content files (cached)
---------------------------------------------------------------------------

local cache = {}

local function read_folder(folder)
  if cache[folder] then return cache[folder] end
  local items = {}
  local ok, files = pcall(pandoc.system.list_directory, PROJECT .. "/" .. folder)
  if ok then
    table.sort(files)
    for _, name in ipairs(files) do
      local slug = name:match("^(.+)%.q?md$")
      if slug and not slug:match("^_") then
        local fh = io.open(PROJECT .. "/" .. folder .. "/" .. name, "r")
        if fh then
          local text = fh:read("a")
          fh:close()
          local okp, doc = pcall(pandoc.read, text, "markdown")
          if okp then
            local meta = doc.meta
            if DRAFTS or not truthy(meta.draft) then
              items[#items + 1] = { slug = slug, meta = meta, folder = folder,
                href = folder .. "/" .. slug .. ".html" }
            end
          end
        end
      end
    end
  end
  cache[folder] = items
  return items
end

local function sorted_artworks()
  local arts = read_folder("artworks")
  local events = read_folder("events")
  -- latest event date for each artwork, used to order works of the same year
  local latest = {}
  for _, e in ipairs(events) do
    for _, a in ipairs(strings(e.meta.artworks)) do
      latest[a] = math.max(latest[a] or 0, sort_key_date(e.meta))
    end
  end
  table.sort(arts, function(x, y)
    local ox, oy = tonumber(str(x.meta.position)) or 0, tonumber(str(y.meta.position)) or 0
    if ox ~= oy then return ox > oy end
    local yx, yy = tonumber(str(x.meta.year)) or 0, tonumber(str(y.meta.year)) or 0
    if yx ~= yy then return yx > yy end
    local lx, ly = latest[x.slug] or 0, latest[y.slug] or 0
    if lx ~= ly then return lx > ly end
    return str(x.meta.title) < str(y.meta.title)
  end)
  return arts
end

local function sorted_events()
  local ev = read_folder("events")
  table.sort(ev, function(x, y)
    local a, b = sort_key_date(x.meta), sort_key_date(y.meta)
    if a ~= b then return a > b end
    local ya, yb = event_year(x.meta) or 0, event_year(y.meta) or 0
    if ya ~= yb then return ya > yb end
    return str(x.meta.title) < str(y.meta.title)
  end)
  return ev
end

local function sorted_lab()
  local items = read_folder("lab")
  table.sort(items, function(x, y)
    local yx, yy = tonumber(str(x.meta.year)) or 0, tonumber(str(y.meta.year)) or 0
    if yx ~= yy then return yx > yy end
    return str(x.meta.title) < str(y.meta.title)
  end)
  return items
end

local function by_order(items)
  table.sort(items, function(x, y)
    local a, b = tonumber(str(x.meta.position)) or 99, tonumber(str(y.meta.position)) or 99
    if a ~= b then return a < b end
    return str(x.meta.title) < str(y.meta.title)
  end)
  return items
end

local SECTION_ITEMS = {
  artworks = sorted_artworks,
  events = sorted_events,
  lab = sorted_lab,
  library = function() return by_order(read_folder("library")) end,
}

-- Main sections shown on the home navigation: artworks.md, events.md,
-- lab.md, library.md (section pages) and the CV (_data/cv.yml)
local function main_sections()
  local out = {}
  for folder, _ in pairs(SECTION_ITEMS) do
    local fh = io.open(PROJECT .. "/" .. folder .. ".md", "r")
    if fh then
      local doc = pandoc.read(fh:read("a"), "markdown")
      fh:close()
      out[#out + 1] = { meta = doc.meta, href = folder .. ".html", key = folder }
    end
  end
  local fh = io.open(PROJECT .. "/_data/cv.yml", "r")
  if fh then
    local doc = pandoc.read("---\n" .. fh:read("a") .. "\n---\n", "markdown")
    fh:close()
    local m = doc.meta
    out[#out + 1] = { meta = { title = m.nav_title or "CV", position = m.position or 99 },
      href = "cv.html", key = "cv" }
  end
  return by_order(out)
end

local function find(folder, slug)
  for _, it in ipairs(read_folder(folder)) do
    if it.slug == slug then return it end
  end
  return nil
end

---------------------------------------------------------------------------
-- Building blocks of the right column
---------------------------------------------------------------------------

local function link(text, href)
  return pandoc.Link(pandoc.Inlines(text), url("/" .. href))
end

-- "Label: value" on one line
local function line(label, inlines)
  local content = pandoc.Inlines({ pandoc.Span(pandoc.Inlines(label .. ":"), { class = "label" }), pandoc.Space() })
  content:extend(inlines)
  return pandoc.Para(content)
end

-- Joins several "Label: value" lines into one paragraph (no blank lines between)
local function group(lines)
  if #lines == 0 then return nil end
  local inl = pandoc.Inlines({})
  for i, p in ipairs(lines) do
    if i > 1 then inl:insert(pandoc.LineBreak()) end
    inl:extend(p.content)
  end
  return pandoc.Para(inl)
end

-- "Label:" followed by one item per line
local function block_list(label, items)
  local inl = pandoc.Inlines({ pandoc.Span(pandoc.Inlines(label .. ":"), { class = "label" }) })
  for _, it in ipairs(items) do
    inl:insert(pandoc.LineBreak())
    inl:extend(it)
  end
  return pandoc.Para(inl)
end

local function meta_inlines(v)
  if v == nil then return pandoc.Inlines({}) end
  local t = pandoc.utils.type(v)
  if t == "Inlines" then return v end
  if t == "Blocks" then return pandoc.utils.blocks_to_inlines(v) end
  return pandoc.Inlines(str(v))
end

local function meta_blocks(v)
  if v == nil then return pandoc.Blocks({}) end
  local t = pandoc.utils.type(v)
  if t == "Blocks" then return v end
  if t == "Inlines" then return pandoc.Blocks({ pandoc.Plain(v) }) end
  return pandoc.Blocks({ pandoc.Plain(pandoc.Inlines(str(v))) })
end

local function images_blocks(v, title)
  local out = pandoc.Blocks({})
  for _, img in ipairs(list(v)) do
    local src, caption
    if type(img) == "table" and img.image then
      src, caption = str(img.image), img.caption
    else
      src = str(img)
    end
    if src ~= "" then
      local cap = caption and meta_inlines(caption) or pandoc.Inlines({})
      local alt = #cap > 0 and stringify(cap) or title
      local im = pandoc.Image(pandoc.Inlines(alt), url(src))
      im.attributes.loading = "lazy"
      local fig = { pandoc.Plain({ im }) }
      if #cap > 0 then
        fig[#fig + 1] = pandoc.Div({ pandoc.Plain(cap) }, { class = "caption" })
      end
      out:insert(pandoc.Div(fig, { class = "figure" }))
    end
  end
  if #out == 0 then return out end
  return pandoc.Blocks({ pandoc.Div(out, { class = "images" }) })
end

-- ---------- Media list (artworks): images, videos, audio in a chosen order ----------

local function urlencode(u)
  local r = u:gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", string.byte(c)) end)
  return r
end

local function youtube_id(u)
  return u:match("youtu%.be/([%w_%-]+)") or u:match("[?&]v=([%w_%-]+)")
      or u:match("/embed/([%w_%-]+)") or u:match("/shorts/([%w_%-]+)") or u:match("/live/([%w_%-]+)")
end

local function iframe(src, attrs, title)
  return '<iframe src="' .. esc(src) .. '" title="' .. esc(title) .. '" loading="lazy" ' .. attrs .. '></iframe>'
end

local function media_item(m, title)
  local kind = str(m.type)
  local cap = m.caption and meta_inlines(m.caption) or pandoc.Inlines({})
  local inner
  if kind == "image" then
    local src = str(m.image)
    if src == "" then return nil end
    local im = pandoc.Image(pandoc.Inlines(#cap > 0 and stringify(cap) or title), url(src))
    im.attributes.loading = "lazy"
    inner = pandoc.Plain({ im })
  elseif kind == "youtube" then
    local id = youtube_id(str(m.url))
    if not id then io.stderr:write("[site] " .. INPUT .. ": YouTube link not recognised: " .. str(m.url) .. "\n"); return nil end
    inner = pandoc.RawBlock("html", iframe("https://www.youtube-nocookie.com/embed/" .. id .. "?rel=0",
      'class="video" allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen', title))
  elseif kind == "soundcloud" then
    local u = str(m.url)
    if u == "" then return nil end
    local set = u:match("/sets/") ~= nil
    local src = "https://w.soundcloud.com/player/?url=" .. urlencode(u) ..
      "&color=%23000000&auto_play=false&hide_related=true&show_comments=false&show_user=true&show_reposts=false&show_teaser=false&visual=false"
    inner = pandoc.RawBlock("html", iframe(src, 'class="audio" height="' .. (set and 360 or 166) .. '" allow="autoplay"', title))
  elseif kind == "bandcamp" then
    -- the embed code is HTML: read it back as written, not as plain text
    local code = pandoc.write(pandoc.Pandoc(meta_blocks(m.code)), "html")
    local src = code:match('src="(https://bandcamp%.com/EmbeddedPlayer/[^"]+)"')
    if not src then io.stderr:write("[site] " .. INPUT .. ": Bandcamp code not recognised\n"); return nil end
    src = src:gsub("bgcol=%x+", "bgcol=ffffff"):gsub("linkcol=%x+", "linkcol=000000")
    local h = tonumber(code:match("height:%s*(%d+)px") or code:match('height="(%d+)"') or "120")
    inner = pandoc.RawBlock("html", iframe(src, 'class="audio" height="' .. h .. '" seamless', title))
  elseif kind == "embed" then
    local b = meta_blocks(m.code)
    if #b == 0 then return nil end
    inner = pandoc.Div(b)
  else
    return nil
  end
  local fig = { inner }
  if #cap > 0 then fig[#fig + 1] = pandoc.Div({ pandoc.Plain(cap) }, { class = "caption" }) end
  return pandoc.Div(fig, { class = "figure media-" .. kind })
end

local function media_blocks(v, title)
  local out = pandoc.Blocks({})
  for _, m in ipairs(list(v)) do
    local b = media_item(m, title)
    if b then out:insert(b) end
  end
  if #out == 0 then return out end
  return pandoc.Blocks({ pandoc.Div(out, { class = "media" }) })
end

local function embeds_blocks(v)
  local out = pandoc.Blocks({})
  for _, e in ipairs(list(v)) do
    local code = (type(e) == "table" and e.code) or e
    local b = meta_blocks(code)
    if #b > 0 then out:insert(pandoc.Div(b, { class = "embed" })) end
  end
  return out
end

local function links_items(v)
  local items = {}
  for _, l in ipairs(list(v)) do
    local u = str(l.url)
    local label = str(l.label)
    if label == "" then label = u end
    if u ~= "" then
      local lk = pandoc.Link(pandoc.Inlines(label), u)
      lk.attributes.target = "_blank"
      lk.attributes.rel = "noopener"
      items[#items + 1] = pandoc.Inlines({ lk })
    end
  end
  return items
end

local function where(meta)
  local parts = {}
  for _, k in ipairs({ "venue", "city", "country" }) do
    local s = str(meta[k])
    if s ~= "" then parts[#parts + 1] = s end
  end
  return table.concat(parts, ", ")
end

---------------------------------------------------------------------------
-- Page layouts
---------------------------------------------------------------------------

local function artwork_page(meta, body)
  local out = pandoc.Blocks({})
  -- the works speak first: media, then the description, then the details
  out:extend(media_blocks(meta.media, str(meta.title)))
  out:extend(embeds_blocks(meta.embeds))            -- older entries, before "media"
  out:extend(images_blocks(meta.images, str(meta.title)))
  if #body > 0 then out:insert(pandoc.Div(body, { class = "description" })) end

  local info = pandoc.Blocks({})
  local kind = str(meta.kind)
  local year = str(meta.year)
  local collab = strings(meta.collaborators)
  local materials = strings(meta.materials)
  local simple = {}
  if kind ~= "" then simple[#simple + 1] = line("Type", pandoc.Inlines(kind)) end
  if year ~= "" then simple[#simple + 1] = line("Year", pandoc.Inlines(year)) end
  if #collab > 0 then simple[#simple + 1] = line("With", pandoc.Inlines(join_and(collab))) end
  if #materials > 0 then simple[#simple + 1] = line("Materials", pandoc.Inlines(table.concat(materials, ", "))) end
  if #simple > 0 then info:insert(group(simple)) end

  local tools = {}
  for _, s in ipairs(strings(meta.tools)) do
    local t = find("lab", s)
    if t then tools[#tools + 1] = { link(str(t.meta.title), t.href) } end
  end
  if #tools > 0 then info:insert(block_list("Tools", tools)) end

  local shown = {}
  for _, e in ipairs(sorted_events()) do
    for _, a in ipairs(strings(e.meta.artworks)) do
      if a == SLUG then
        local inl = pandoc.Inlines({ link(str(e.meta.title), e.href) })
        local y = event_year(e.meta)
        if y then inl:insert(pandoc.Str(" (" .. y .. ")")) end
        shown[#shown + 1] = inl
      end
    end
  end
  if #shown > 0 then info:insert(block_list("Exhibited at", shown)) end

  local cols = {}
  for _, c in ipairs(list(meta.collections)) do
    local parts = {}
    for _, k in ipairs({ "name", "city", "country" }) do
      if str(c[k]) ~= "" then parts[#parts + 1] = str(c[k]) end
    end
    if #parts > 0 then cols[#cols + 1] = pandoc.Inlines(table.concat(parts, ", ")) end
  end
  if #cols > 0 then info:insert(block_list(#cols == 1 and "Collection" or "Collections", cols)) end

  local lks = links_items(meta.links)
  if #lks > 0 then info:insert(block_list("Links", lks)) end

  if #info > 0 then out:insert(pandoc.Div(info, { class = "info" })) end
  return out
end

local function event_page(meta, body)
  local out = pandoc.Blocks({})
  local head = pandoc.Inlines({})
  local w, d = where(meta), format_dates(meta)
  local parts = {}
  if str(meta.kind) ~= "" then parts[#parts + 1] = pandoc.Span(pandoc.Inlines(str(meta.kind)), { class = "label" }) end
  if w ~= "" then parts[#parts + 1] = pandoc.Span(pandoc.Inlines(w)) end
  if d ~= "" then parts[#parts + 1] = pandoc.Span(pandoc.Inlines(d), { class = "date" }) end
  for i, sp in ipairs(parts) do
    if i > 1 then head:insert(pandoc.LineBreak()) end
    head:insert(sp)
  end
  if #head > 0 then out:insert(pandoc.Div({ pandoc.Para(head) }, { class = "info first" })) end
  out:extend(body)

  local info = pandoc.Blocks({})
  local arts = {}
  for _, s in ipairs(strings(meta.artworks)) do
    local a = find("artworks", s)
    if a then arts[#arts + 1] = { link(str(a.meta.title), a.href) } end
  end
  -- works without their own page (e.g. workshops, early pieces)
  for _, w in ipairs(list(meta.other_works)) do
    local t = str(w.title)
    if t ~= "" then arts[#arts + 1] = pandoc.Inlines(t) end
  end
  if #arts > 0 then
    info:insert(block_list(#arts == 1 and "Artwork exhibited" or "Artworks exhibited", arts))
  end
  local lks = links_items(meta.links)
  if #lks > 0 then info:insert(block_list("Links", lks)) end
  if #info > 0 then out:insert(pandoc.Div(info, { class = "info" })) end
  out:extend(images_blocks(meta.images, str(meta.title)))
  return out
end

local function lab_page(meta, body)
  local out = pandoc.Blocks({})
  -- media before or after the description, as chosen in each entry;
  -- the details (type, year, links…) always come last
  local media = media_blocks(meta.media, str(meta.title))
  media:extend(embeds_blocks(meta.embeds))                -- older entries
  media:extend(images_blocks(meta.images, str(meta.title)))
  local desc = #body > 0 and pandoc.Blocks({ pandoc.Div(body, { class = "description" }) }) or pandoc.Blocks({})
  if str(meta.media_position) == "before" then
    out:extend(media); out:extend(desc)
  else
    out:extend(desc); out:extend(media)
  end
  local info = pandoc.Blocks({})
  local simple = {}
  for _, f in ipairs({ { "kind", "Type" }, { "year", "Year" }, { "license_name", "License" } }) do
    local s = str(meta[f[1]])
    if s ~= "" then simple[#simple + 1] = line(f[2], pandoc.Inlines(s)) end
  end
  local collab = strings(meta.collaborators)
  if #collab > 0 then simple[#simple + 1] = line("With", pandoc.Inlines(join_and(collab))) end
  if #simple > 0 then info:insert(group(simple)) end
  local lks = links_items(meta.links)
  if #lks > 0 then info:insert(block_list("Links", lks)) end
  local used = {}
  for _, a in ipairs(sorted_artworks()) do
    for _, t in ipairs(strings(a.meta.tools)) do
      if t == SLUG then used[#used + 1] = { link(str(a.meta.title), a.href) } end
    end
  end
  if #used > 0 then info:insert(block_list("Used in", used)) end
  if #info > 0 then out:insert(pandoc.Div(info, { class = "info" })) end
  return out
end

-- Bibliography-style entry: "Author. Year. *Title*. Publisher."
local function library_entry(e)
  local inl = pandoc.Inlines({})
  local function add_text(s)
    s = str(s)
    if s == "" then return end
    if #inl > 0 then inl:insert(pandoc.Space()) end
    if not s:match("[%.%?!]$") then s = s .. "." end
    inl:extend(pandoc.Inlines(s))
  end
  add_text(e.author)
  add_text(e.year)
  local title = str(e.title)
  if title ~= "" then
    if #inl > 0 then inl:insert(pandoc.Space()) end
    local t = pandoc.Emph(meta_inlines(e.title))
    local u = str(e.url)
    if u ~= "" then
      t = pandoc.Link({ t }, u)
      t.attributes.target = "_blank"
      t.attributes.rel = "noopener"
    end
    inl:insert(t)
    if not title:match("[%.%?!]$") then inl:insert(pandoc.Str(".")) end
  end
  add_text(e.publisher)
  local note = str(e.note)
  if note ~= "" then
    inl:insert(pandoc.Space())
    inl:insert(pandoc.Span(pandoc.Inlines(note), { class = "note" }))
  end
  return pandoc.Para(inl)
end

-- Alphabetical key that ignores accents, as in a printed index:
-- Čehov sorts with C, Pálfi with P, Guédiguian with G.
local FOLD = {}
do
  local groups = {
    a = "àáâãäåāăą", c = "çćĉċč", d = "ďđ", e = "èéêëēĕėęě", g = "ĝğġģ", h = "ĥħ",
    i = "ìíîïĩīĭįı", j = "ĵ", k = "ķ", l = "ĺļľŀł", n = "ñńņňŉ", o = "òóôõöøōŏő",
    r = "ŕŗř", s = "śŝşšș", t = "ţťŧț", u = "ùúûüũūŭůűų", w = "ŵ", y = "ýÿŷ", z = "źżž",
    ae = "æ", oe = "œ", ss = "ß",
  }
  for base, chars in pairs(groups) do
    for _, cp in utf8.codes(chars) do
      FOLD[utf8.char(cp)] = base
      local up = utf8.char(cp):upper()
      FOLD[up] = base
    end
  end
end

local function sort_key(s)
  s = pandoc.text.lower(str(s))
  local out = {}
  for _, cp in utf8.codes(s) do
    if not (cp >= 0x300 and cp <= 0x36F) then          -- drop combining accents
      local ch = utf8.char(cp)
      out[#out + 1] = FOLD[ch] or ch
    end
  end
  return table.concat(out)
end

local function library_page(meta, body)
  local out = pandoc.Blocks({})
  out:extend(body)
  local entries = {}
  for _, e in ipairs(list(meta.entries)) do entries[#entries + 1] = e end
  if str(meta.sort) ~= "manual" then
    table.sort(entries, function(a, b)
      local x, y = sort_key(a.author), sort_key(b.author)
      if x ~= y then return x < y end
      return str(a.year) < str(b.year)
    end)
  end
  -- as in a printed bibliography: from the second work of the same
  -- author on, the name is replaced by a dash and the entries form a group
  local bib = pandoc.Blocks({})
  local last = nil
  for _, e in ipairs(entries) do
    local who = str(e.author)
    local same = who ~= "" and last ~= nil and who:lower() == last:lower()
    local shown = e
    if same then
      shown = {}
      for k, v in pairs(e) do shown[k] = v end
      shown.author = "———"
    end
    bib:insert(pandoc.Div({ library_entry(shown) }, { class = same and "bib-entry same-author" or "bib-entry" }))
    last = who
  end
  out:insert(pandoc.Div(bib, { class = "bibliography" }))
  return out
end

-- ---------- CV: one formatting rule per type of section ----------
--
-- Every entry of a section is written with the same pattern, so the
-- whole CV reads uniformly. Each function returns
--   { period = "2020–2023", inlines = <formatted line>, details = ... }

local function txt(s) return pandoc.Inlines(s) end

local function joined(parts, sep)
  local inl = pandoc.Inlines({})
  local first = true
  for _, p in ipairs(parts) do
    if p and #p > 0 then
      if not first then inl:extend(txt(sep or ", ")) end
      inl:extend(p)
      first = false
    end
  end
  return inl
end

local function field(v) local x = str(v); return x ~= "" and meta_inlines(v) or nil end
-- “Title” — quotes already inside the title become single quotes: “A ‘B’”
local function quoted(v)
  local x = str(v)
  if x == "" then return nil end
  x = x:gsub("“", "‘"):gsub("”", "’"):gsub('"(.-)"', "‘%1’")
  return txt("“" .. x .. "”")
end
local function italic(v) local x = str(v); return x ~= "" and pandoc.Inlines({ pandoc.Emph(meta_inlines(v)) }) or nil end

local function period_of(e)
  local a, b = str(e.start), str(e["end"])
  if a == "" then return b end
  if b == "" or b == a then return a end
  return a .. "–" .. b
end

local function finish(inl)
  local last = stringify(inl)
  if not last:match("[%.%?!]$") then inl:insert(pandoc.Str(".")) end
  return inl
end

-- keeps the non-empty parts, in order (a table literal with empty
-- values has "holes", so ipairs alone would stop at the first one)
local function cleanpart(t)
  local keys = {}
  for k in pairs(t) do if type(k) == "number" then keys[#keys + 1] = k end end
  table.sort(keys)
  local out = {}
  for _, k in ipairs(keys) do out[#out + 1] = t[k] end
  return out
end

local FORMAT = {}

-- Degree, Institution, City.
FORMAT.education = function(e)
  return { period = period_of(e), details = e.details,
    inlines = finish(joined(cleanpart({ field(e.degree), field(e.institution), field(e.city) }))) }
end

-- Role, “Course”, Prof. Name, Institution, City.
FORMAT.teaching = function(e)
  local prof = str(e.instructor) ~= "" and txt("Prof. " .. str(e.instructor)) or nil
  return { period = period_of(e), details = e.details,
    inlines = finish(joined(cleanpart({ field(e.role), quoted(e.course), prof, field(e.institution), field(e.city) }))) }
end

-- Role, “Project”, Organization, City, Country.
FORMAT.collaborations = function(e)
  local org = field(e.organization)
  if org and str(e.url) ~= "" then
    local lk = pandoc.Link(org, str(e.url)); lk.attributes.target = "_blank"; lk.attributes.rel = "noopener"
    org = pandoc.Inlines({ lk })
  end
  return { period = period_of(e), details = e.details,
    inlines = finish(joined(cleanpart({ field(e.role), quoted(e.project), org, field(e.city), field(e.country) }))) }
end

-- Kind, “Title”, Organizer, City.
FORMAT.conferences = function(e)
  return { period = str(e.year), details = e.details,
    inlines = finish(joined(cleanpart({ field(e.kind), quoted(e.title), field(e.organizer), field(e.city) }))) }
end

-- Author. Year. “Title.” *Container*, vol. X, no. Y, pp. Z. Publisher, City.
FORMAT.publications = function(e)
  local inl = pandoc.Inlines({})
  local function sentence(x)
    if not x or #x == 0 then return end
    if #inl > 0 then inl:insert(pandoc.Space()) end
    inl:extend(x)
    if not stringify(x):match("[%.%?!”]$") then inl:insert(pandoc.Str(".")) end
  end
  sentence(field(e.author))
  sentence(field(e.year))
  if str(e.title) ~= "" then sentence(txt("“" .. str(e.title):gsub("[%.]$", "") .. ".”")) end
  local cont = cleanpart({ italic(e.container),
    str(e.volume) ~= "" and txt("vol. " .. str(e.volume)) or nil,
    str(e.issue) ~= "" and txt("no. " .. str(e.issue)) or nil,
    str(e.pages) ~= "" and txt("pp. " .. str(e.pages)) or nil })
  if #cont > 0 then sentence(joined(cont)) end
  local pub = cleanpart({ field(e.publisher), field(e.city) })
  if #pub > 0 then sentence(joined(pub)) end
  if str(e.url) ~= "" then
    local lk = pandoc.Link(txt(str(e.url)), str(e.url)); lk.attributes.target = "_blank"
    inl:insert(pandoc.Space()); inl:insert(lk)
  end
  return { period = "", inlines = inl, details = e.details }
end

-- **Label:** text.
FORMAT.skills = function(e)
  local inl = pandoc.Inlines({})
  if str(e.label) ~= "" then
    inl:insert(pandoc.Strong(txt(str(e.label) .. ":")))
    inl:insert(pandoc.Space())
  end
  inl:extend(meta_inlines(e.text))
  return { period = "", inlines = finish(inl), details = e.details }
end

-- Kind, “Title”, Venue, City, Country – *Work*, kind; *Work*, kind.
local function exhibitions_from_events()
  local out = {}
  for _, e in ipairs(sorted_events()) do
    local m = e.meta
    local complete = true
    for _, f in ipairs({ "title", "kind", "city", "country" }) do
      if str(m[f]) == "" then complete = false end
    end
    if not event_year(m) then complete = false end
    if #strings(m.artworks) == 0 and #list(m.other_works) == 0 then complete = false end
    -- incomplete events stay out of the CV until all fields are filled in
    if complete and not truthy(m.hide_from_cv) then
      local inl = joined(cleanpart({ field(m.kind), quoted(m.title), field(m.venue), field(m.city), field(m.country) }))
      local works = {}
      for _, s in ipairs(strings(m.artworks)) do
        local a = find("artworks", s)
        if a then works[#works + 1] = { title = a.meta.title, kind = a.meta.kind } end
      end
      for _, w in ipairs(list(m.other_works)) do
        if str(w.title) ~= "" then works[#works + 1] = { title = w.title, kind = w.kind } end
      end
      for i, w in ipairs(works) do
        inl:extend(txt(i == 1 and " – " or "; "))
        inl:extend(joined(cleanpart({ italic(w.title), field(w.kind) })))
      end
      local y = event_year(m)
      out[#out + 1] = { period = y and tostring(y) or "", inlines = finish(inl) }
    end
  end
  return out
end

-- *Title*, kind, year. Collection, City, Country.
local function collections_from_artworks()
  local out = {}
  for _, a in ipairs(sorted_artworks()) do
    for _, c in ipairs(list(a.meta.collections)) do
      local inl = finish(joined(cleanpart({ italic(a.meta.title), field(a.meta.kind), field(a.meta.year) })))
      inl:insert(pandoc.Space())
      inl:extend(finish(joined(cleanpart({ field(c.name), field(c.city), field(c.country) }))))
      out[#out + 1] = { period = "", inlines = inl }
    end
  end
  return out
end

local AUTO = { exhibitions = exhibitions_from_events, collections = collections_from_artworks }

-- Where a CV section or entry is shown: "both" (default), "web" or "pdf"
local function shown_in(v, is_html)
  local w = str(v)
  if w == "" or w == "both" then return true end
  if is_html then return w == "web" end
  return w == "pdf"
end

local function cv_sections(meta, is_html)
  local out = {}
  for _, sec in ipairs(list(meta.sections)) do
    local kind = str(sec.type)
    if shown_in(sec.show_in, is_html) then
      local entries = {}
      if AUTO[kind] then
        entries = AUTO[kind]()
      elseif FORMAT[kind] then
        for _, e in ipairs(list(sec.entries)) do
          if not (is_html and truthy(e.pdf_only)) then
            local r = FORMAT[kind](e)
            if #r.inlines > 0 then entries[#entries + 1] = r end
          end
        end
      else
        io.stderr:write("[site] CV: unknown section type '" .. kind .. "'\n")
      end
      if #entries > 0 then out[#out + 1] = { title = str(sec.title), entries = entries } end
    end
  end
  return out
end

-- ---------- PDF (Typst) ----------

local function ty(inlines)
  local t = pandoc.write(pandoc.Pandoc({ pandoc.Plain(inlines) }), "typst")
  return trim(t)
end

-- multi-line text: each line on its own line
local function ty_lines(v)
  if v == nil then return "" end
  local inl = meta_inlines(v):walk({ SoftBreak = function() return pandoc.LineBreak() end })
  return ty(inl)
end

local function ty_str(s)
  return ty(pandoc.Inlines(s))
end

local function ty_path(p)
  p = str(p):gsub("^/", "")
  return '"' .. p:gsub('"', '\\"') .. '"'
end

local function cv_typst(meta)
  local h = meta.pdf_header or {}
  local t = {}
  local function add(x) t[#t + 1] = x end
  add('#let mono(size: 8pt, body) = text(font: "Fragment Mono", size: size, body)')

  -- header: name, subtitle, personal details | photo
  local left = {}
  left[#left + 1] = '#text(size: 17pt, weight: 500)[' .. ty_str(str(h.name) ~= "" and str(h.name) or "Enrico Turletti") .. ']'
  if str(h.subtitle) ~= "" then
    left[#left + 1] = '#v(0.3em)#mono(size: 9pt)[' .. ty_str(str(h.subtitle)) .. ']'
  end
  local rows = {}
  for _, d in ipairs(list(h.details)) do
    if str(d.value) ~= "" then
      rows[#rows + 1] = '[#mono[' .. ty_str(str(d.label)) .. ']], [' .. ty(meta_inlines(d.value)) .. ']'
    end
  end
  if #rows > 0 then
    left[#left + 1] = '#v(1.1em)#grid(columns: (auto, 1fr), column-gutter: 1em, row-gutter: 0.55em, '
      .. table.concat(rows, ", ") .. ')'
  end
  local photo = str(h.photo)
  if photo ~= "" then
    add('#grid(columns: (1fr, 3.6cm), column-gutter: 1cm, [' .. table.concat(left, "\n") ..
      '], [#image(' .. ty_path(photo) .. ', width: 100%)])')
  else
    add(table.concat(left, "\n"))
  end

  -- sections
  for _, sec in ipairs(cv_sections(meta, false)) do
    add('#block(above: 2.4em, below: 0.9em, sticky: true)[#mono(size: 9.5pt)[' .. ty_str(sec.title) .. ']]')
    local cells = {}
    local last_period = nil
    for _, e in ipairs(sec.entries) do
      local per = e.period
      -- in the exhibitions list the year is written once per group
      if per ~= "" and per == last_period and str(e.details) == "" and #per == 4 then per = "" else last_period = e.period end
      local body = ty(e.inlines)
      if e.details and str(e.details) ~= "" then
        body = body .. ' \\\n#text(fill: luma(70))[' .. ty_lines(e.details) .. ']'
      end
      cells[#cells + 1] = '[#mono[' .. ty_str(per) .. ']], [' .. body .. ']'
    end
    add('#grid(columns: (2.3cm, 1fr), column-gutter: 0.4cm, row-gutter: 0.85em, ' .. table.concat(cells, ",\n") .. ')')
  end

  -- footer: declaration, place and date, signature
  local f = meta.pdf_footer or {}
  local foot = {}
  if str(f.declaration) ~= "" then foot[#foot + 1] = '#text(size: 9pt)[' .. ty(meta_inlines(f.declaration)) .. ']' end
  local date = str(f.date)
  if date == "" then date = os.date("%Y.%m.%d") end
  local place = str(f.place)
  if place ~= "" or str(f.declaration) ~= "" then
    foot[#foot + 1] = '#v(0.6em)#text(size: 9pt)[' .. ty_str((place ~= "" and (place .. ", ") or "") .. date) .. ']'
  end
  if str(f.signature) ~= "" then
    foot[#foot + 1] = '#v(0.4em)#align(right)[#image(' .. ty_path(f.signature) .. ', width: 4.5cm)]'
  end
  if #foot > 0 then add('#v(2.6em)\n#block(breakable: false)[' .. table.concat(foot, "\n") .. ']') end

  return pandoc.Blocks({ pandoc.RawBlock("typst", table.concat(t, "\n\n")) })
end

-- ---------- Web page ----------

local function cv_page(meta, body, is_html)
  if not is_html then return cv_typst(meta) end
  local out = pandoc.Blocks({})
  out:extend(body)
  for _, sec in ipairs(cv_sections(meta, true)) do
    local rows = pandoc.Blocks({})
    local last = nil
    for _, e in ipairs(sec.entries) do
      -- like in the PDF, a repeated year is written once
      local per = e.period
      if per ~= "" and per == last and #per == 4 then per = "" else last = e.period end
      rows:insert(pandoc.Div({
        pandoc.Div({ pandoc.Plain(pandoc.Inlines(per)) }, { class = "cv-period date" }),
        pandoc.Div({ pandoc.Plain(e.inlines) }, { class = "cv-text" }),
      }, { class = "cv-row" }))
    end
    out:insert(pandoc.Div({
      pandoc.Para({ pandoc.Span(pandoc.Inlines(sec.title .. ":"), { class = "label" }) }),
      pandoc.Div(rows, { class = "cv-list" }),
    }, { class = "cv-section" }))
  end
  local pdf = str(meta.pdf)
  local href = pdf ~= "" and url(pdf) or "cv.pdf"
  local lk = pandoc.Link(pandoc.Inlines(str(meta.download_label) ~= "" and str(meta.download_label) or "Download full CV"), href)
  lk.attributes.download = ""
  out:insert(pandoc.Para({ lk }))
  return out
end

local function home_page(meta, body)
  local out = pandoc.Blocks({})
  out:extend(body)
  local lines = {}
  for _, c in ipairs(list(meta.contacts)) do
    local label, text, u = str(c.label), str(c.text), str(c.url)
    local inl = pandoc.Inlines({})
    if label ~= "" then inl:extend(pandoc.Inlines(label .. ": ")) end
    if u ~= "" then
      local lk = pandoc.Link(pandoc.Inlines(text ~= "" and text or u), u)
      if not u:match("^mailto:") then
        lk.attributes.target = "_blank"
        lk.attributes.rel = "me noopener"
      end
      inl:insert(lk)
    else
      inl:extend(pandoc.Inlines(text))
    end
    lines[#lines + 1] = inl
  end
  if #lines > 0 then
    local inl = pandoc.Inlines({})
    for i, l in ipairs(lines) do
      if i > 1 then inl:insert(pandoc.LineBreak()) end
      inl:extend(l)
    end
    out:insert(pandoc.Div({ pandoc.Para(inl) }, { class = "contacts" }))
  end
  return out
end

---------------------------------------------------------------------------
-- Left column
---------------------------------------------------------------------------

local function nav_html(site_title, mode, current_href)
  local h = {}
  h[#h + 1] = '<a class="site-title" href="' .. ROOT .. 'index.html">' .. esc(site_title) .. '</a>'
  h[#h + 1] = '<ul class="nav-list">'
  local items
  if mode == "home" then
    items = main_sections()
  else
    items = SECTION_ITEMS[mode]()
  end
  for _, it in ipairs(items) do
    local label = str(it.meta.nav_title)
    if label == "" then label = str(it.meta.title) end
    local cls = (it.href == current_href) and ' class="active" aria-current="page"' or ""
    h[#h + 1] = '<li><a' .. cls .. ' href="' .. ROOT .. it.href .. '">' .. esc(label) .. '</a></li>'
  end
  h[#h + 1] = '</ul>'
  if mode ~= "home" then
    h[#h + 1] = '<a class="back" href="' .. ROOT .. 'index.html">&larr; return to index</a>'
  end
  return table.concat(h, "\n")
end

---------------------------------------------------------------------------
-- Site settings (_data/site.yml, edited from the admin panel)
---------------------------------------------------------------------------

local function site_settings()
  local fh = io.open(PROJECT .. "/_data/site.yml", "r")
  if not fh then return {} end
  local doc = pandoc.read("---\n" .. fh:read("a") .. "\n---\n", "markdown")
  fh:close()
  return doc.meta
end
local SETTINGS = site_settings()

---------------------------------------------------------------------------
-- Required fields: incomplete pages are listed while the site is built
---------------------------------------------------------------------------

local REQUIRED = {
  artworks = { "title", "year", "kind", "materials" },
  events = { "title", "kind", "city", "country", "year" },
  lab = { "title", "kind", "year" },
}

local function check_required(kind, meta, body)
  if truthy(meta.draft) then return end
  local missing = {}
  for _, f in ipairs(REQUIRED[kind] or {}) do
    if str(meta[f]) == "" then missing[#missing + 1] = f end
  end
  if (kind == "artworks" or kind == "lab") and #body == 0 then missing[#missing + 1] = "description" end
  if kind == "events" and #strings(meta.artworks) == 0 and #list(meta.other_works) == 0 then
    missing[#missing + 1] = "artworks or other_works"
  end
  if kind == "library" then
    for i, e in ipairs(list(meta.entries)) do
      for _, f in ipairs({ "author", "year", "title", "publisher" }) do
        if str(e[f]) == "" then missing[#missing + 1] = "entry " .. i .. ": " .. f end
      end
    end
  end
  if #missing > 0 then
    io.stderr:write("[site] INCOMPLETE " .. INPUT .. " — missing: " .. table.concat(missing, ", ") .. "\n")
  end
end

---------------------------------------------------------------------------
-- Main
---------------------------------------------------------------------------

function Pandoc(doc)
  local meta = doc.meta
  local is_html = quarto.doc.is_format("html")
  local site_title = "Enrico Turletti"
  if meta.website and meta.website.title then site_title = str(meta.website.title) end

  local kind, mode
  if INPUT == "index.md" then
    kind, mode = "home", "home"
  elseif INPUT == "cv.md" then
    kind, mode = "cv", "home"
  elseif FOLDER == "" and SECTION_ITEMS[SLUG] then
    kind, mode = "section", SLUG
  elseif SECTION_ITEMS[FOLDER] then
    kind, mode = FOLDER, FOLDER
  else
    return doc
  end

  local body = doc.blocks
  if quarto.doc.is_format("html") then check_required(kind, meta, body) end
  local content
  if kind == "artworks" then content = artwork_page(meta, body)
  elseif kind == "events" then content = event_page(meta, body)
  elseif kind == "lab" then content = lab_page(meta, body)
  elseif kind == "library" then content = library_page(meta, body)
  elseif kind == "cv" then content = cv_page(meta, body, is_html)
  elseif kind == "home" then content = home_page(meta, body)
  else content = body end

  if not is_html then
    -- PDF version (CV): name as title, page name as subtitle
    if kind == "cv" then
      doc.meta.title = nil
      doc.meta.subtitle = nil
    end
    doc.blocks = content
    return doc
  end

  -- Accessible page heading (hidden: the title is already underlined in the navigation)
  if kind ~= "home" then
    content:insert(1, pandoc.RawBlock("html", '<h1 class="visually-hidden">' .. esc(str(meta.title)) .. '</h1>'))
  end

  local current = (kind == "cv") and "cv.html" or INPUT:gsub("%.q?md$", ".html")
  local nav = pandoc.RawBlock("html",
    '<nav class="site-nav" aria-label="Site navigation">\n' .. nav_html(site_title, mode, current) .. '\n</nav>')
  local bar = pandoc.RawBlock("html",
    '<div class="mobile-bar" aria-hidden="true">\n' ..
    '<a class="site-title" href="' .. ROOT .. 'index.html">' .. esc(site_title) .. '</a>\n' ..
    '<button type="button" class="to-top" aria-label="Back to top">&uarr;</button>\n</div>\n' ..
    '<script src="' .. ROOT .. 'assets/site.js" defer></script>')
  doc.blocks = pandoc.Blocks({
    bar,
    pandoc.Div({
      nav,
      pandoc.Div({ pandoc.Div(content, { class = "site-content" }) }, { class = "site-main" }),
    }, { class = "site site-" .. kind .. " math-" .. (str(SETTINGS.math_font) == "sans" and "sans" or "serif") })
  })
  return doc
end

-- Tables written in the descriptions: a column whose cells are all
-- measurements (they start with a number) is set in mono and aligned
-- right, like an instrument readout; empty header rows are dropped.
local function is_numeric(cell)
  local t = trim(stringify(cell.contents))
  return t:match("^[%+%-−±~≈<>]?%s*%d") ~= nil
end

function Table(tbl)
  local rows = {}
  for _, body in ipairs(tbl.bodies) do
    for _, r in ipairs(body.body) do rows[#rows + 1] = r end
  end
  local ncols = #tbl.colspecs
  for c = 1, ncols do
    local numeric, seen = true, 0
    for _, r in ipairs(rows) do
      local cell = r.cells[c]
      if cell and trim(stringify(cell.contents)) ~= "" then
        seen = seen + 1
        if not is_numeric(cell) then numeric = false end
      end
    end
    if numeric and seen > 0 then
      for _, r in ipairs(rows) do
        local cell = r.cells[c]
        if cell then cell.attr.classes:insert("num") end
      end
      if tbl.colspecs[c][1] == "AlignDefault" then tbl.colspecs[c][1] = "AlignRight" end
    end
  end
  -- drop a header row with no text (written as | | | in Markdown)
  local head_text = ""
  for _, r in ipairs(tbl.head.rows) do head_text = head_text .. stringify(r) end
  if trim(head_text) == "" then tbl.head.rows = pandoc.List({}) end
  return pandoc.Div({ tbl }, { class = "table-wrap" })
end

-- Root-relative paths written inside the free text ("/images/…") also work
function Image(el)
  el.src = url(el.src)
  return el
end

function Link(el)
  if el.target:match("^https?:") then
    el.attributes.target = "_blank"
    el.attributes.rel = "noopener"
  elseif el.target:sub(1, 1) == "/" then
    el.target = url(el.target)
  end
  return el
end

return {
  { Image = Image, Link = Link, Table = Table },
  { Pandoc = Pandoc },
}

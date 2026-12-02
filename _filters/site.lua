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
local function format_dates(meta)
  local label = str(meta.date_label)
  if label ~= "" then return label end
  local a, b = parse_date(meta.date_start), parse_date(meta.date_end)
  if not a then return "" end
  local function full(x)
    if not x.m then return tostring(x.y) end
    if not x.d then return MONTHS[x.m] .. " " .. x.y end
    return x.d .. " " .. MONTHS[x.m] .. " " .. x.y
  end
  if not b or (b.y == a.y and b.m == a.m and b.d == a.d) then return full(a) end
  if a.d and b.d and a.y == b.y and a.m == b.m then
    return a.d .. "–" .. b.d .. " " .. MONTHS[a.m] .. " " .. a.y
  end
  if a.d and b.d and a.y == b.y then
    return a.d .. " " .. MONTHS[a.m] .. " – " .. b.d .. " " .. MONTHS[b.m] .. " " .. a.y
  end
  return full(a) .. " – " .. full(b)
end

local function event_year(meta)
  local d = parse_date(meta.date_start)
  if d then return d.y end
  local y = str(meta.date_label):match("(%d%d%d%d)")
  return y and tonumber(y) or nil
end

-- Number used to order events (most recent first). When only a free
-- "date_label" such as "Summer 2024" is given, its year is used.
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
    local ox, oy = tonumber(str(x.meta.order)) or 0, tonumber(str(y.meta.order)) or 0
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
    local a, b = tonumber(str(x.meta.order)) or 99, tonumber(str(y.meta.order)) or 99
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
    out[#out + 1] = { meta = { title = m.nav_title or "CV", order = m.order or 99 },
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
  for _, k in ipairs({ "venue", "location" }) do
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
  out:extend(body)
  out:extend(embeds_blocks(meta.embeds))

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

  local lks = links_items(meta.links)
  if #lks > 0 then info:insert(block_list("Links", lks)) end

  if #info > 0 then out:insert(pandoc.Div(info, { class = "info" })) end
  out:extend(images_blocks(meta.images, str(meta.title)))
  return out
end

local function event_page(meta, body)
  local out = pandoc.Blocks({})
  local head = pandoc.Inlines({})
  local w, d = where(meta), format_dates(meta)
  if str(meta.kind) ~= "" then head:insert(pandoc.Str(str(meta.kind))) end
  for _, s in ipairs({ w, d }) do
    if s ~= "" then
      if #head > 0 then head:insert(pandoc.LineBreak()) end
      head:extend(pandoc.Inlines(s))
    end
  end
  if #head > 0 then out:insert(pandoc.Div({ pandoc.Para(head) }, { class = "info first" })) end
  out:extend(body)

  local info = pandoc.Blocks({})
  local arts = {}
  for _, s in ipairs(strings(meta.artworks)) do
    local a = find("artworks", s)
    if a then arts[#arts + 1] = { link(str(a.meta.title), a.href) } end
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
  out:extend(body)
  out:extend(embeds_blocks(meta.embeds))
  local info = pandoc.Blocks({})
  local simple = {}
  for _, f in ipairs({ { "kind", "Type" }, { "year", "Year" }, { "license", "License" } }) do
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
  out:extend(images_blocks(meta.images, str(meta.title)))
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

local function library_page(meta, body)
  local out = pandoc.Blocks({})
  out:extend(body)
  local entries = {}
  for _, e in ipairs(list(meta.entries)) do entries[#entries + 1] = e end
  if str(meta.sort) ~= "manual" then
    table.sort(entries, function(a, b)
      local x, y = str(a.author):lower(), str(b.author):lower()
      if x ~= y then return x < y end
      return str(a.year) < str(b.year)
    end)
  end
  local bib = pandoc.Blocks({})
  for _, e in ipairs(entries) do bib:insert(library_entry(e)) end
  out:insert(pandoc.Div(bib, { class = "bibliography" }))
  return out
end

-- Automatic "Exhibitions" entries built from the events
local function exhibitions_from_events()
  local out = {}
  for _, e in ipairs(sorted_events()) do
    if not truthy(e.meta.hide_from_cv) then
      local inl = pandoc.Inlines({})
      local y = event_year(e.meta)
      if y then inl:extend(pandoc.Inlines("(" .. y .. ")")) end
      local kind = str(e.meta.kind)
      local head = {}
      if kind ~= "" then head[#head + 1] = kind end
      head[#head + 1] = "“" .. str(e.meta.title) .. "”"
      local w = where(e.meta)
      if w ~= "" then head[#head + 1] = w end
      if #inl > 0 then inl:insert(pandoc.Space()) end
      inl:extend(pandoc.Inlines(table.concat(head, ", ")))
      local arts = {}
      for _, s in ipairs(strings(e.meta.artworks)) do
        local a = find("artworks", s)
        if a then
          local t = str(a.meta.title)
          if str(a.meta.kind) ~= "" then t = t .. ", " .. str(a.meta.kind) end
          arts[#arts + 1] = t
        end
      end
      if #arts > 0 then
        inl:extend(pandoc.Inlines(" – " .. table.concat(arts, "; ") .. "."))
      else
        inl:insert(pandoc.Str("."))
      end
      out[#out + 1] = inl
    end
  end
  return out
end

local function cv_page(meta, body, is_html)
  local out = pandoc.Blocks({})
  out:extend(body)
  for _, sec in ipairs(list(meta.sections)) do
    local title = str(sec.title)
    local entries = {}
    if str(sec.auto) == "events" then
      entries = exhibitions_from_events()
    end
    for _, e in ipairs(list(sec.entries)) do
      local v = (type(e) == "table" and e.text) or e
      local inl = meta_inlines(v)
      if #inl > 0 then entries[#entries + 1] = inl end
    end
    if #entries > 0 then
      if is_html then
        out:insert(block_list(title, entries))
      else
        out:insert(pandoc.Header(2, pandoc.Inlines(title)))
        for _, inl in ipairs(entries) do out:insert(pandoc.Para(inl)) end
      end
    end
  end
  if is_html then
    local pdf = str(meta.pdf)
    local href = pdf ~= "" and url(pdf) or "cv.pdf"
    local lk = pandoc.Link(pandoc.Inlines(str(meta.download_label) ~= "" and str(meta.download_label) or "Download full CV"), href)
    lk.attributes.download = ""
    out:insert(pandoc.Para({ lk }))
  end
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
      doc.meta.subtitle = pandoc.Inlines(str(meta.title))
      doc.meta.title = pandoc.Inlines(site_title)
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
  doc.blocks = pandoc.Blocks({
    pandoc.Div({ nav, pandoc.Div(content, { class = "site-content" }) }, { class = "site site-" .. kind })
  })
  return doc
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
  { Image = Image, Link = Link },
  { Pandoc = Pandoc },
}

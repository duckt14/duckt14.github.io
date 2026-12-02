---
# Technical file: the CV content lives in _data/cv.yml
# (edit it from the admin panel, section "Pages" → "CV").
# This file only says how to produce the web page and the PDF.
metadata-files:
  - _data/cv.yml
format:
  html: default
  typst:
    papersize: a4
    margin:
      x: 2cm
      y: 2cm
    mainfont: Liberation Sans
    fontsize: 9.5pt
    page-numbering: "1 / 1"
    font-paths:
      - assets/fonts
    output-file: cv.pdf
    include-before-body:
      - text: |
          #set par(justify: false)
          #set text(hyphenate: false)
---

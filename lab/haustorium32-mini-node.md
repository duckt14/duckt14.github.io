---
title: HAUSTORIUM32 Mini Node
draft: false
kind: Hardware
year: 2026
media_position: before
media:
  - type: image
    image: /images/uploads/haustorium32_mini_node-front.webp
  - type: image
    image: /images/uploads/haustorium32_mini_node-board.webp
  - type: image
    image: /images/uploads/haustorium32_mini_node-case.webp
---

A small, battery-free instrument that listens to the electrical life of a
plant and sends what it hears to a computer over the air.

## What it does

Plants carry faint electrical signals through their tissue. These are not
metaphors: they are real voltages, rising and falling over seconds and
minutes as the organism responds to light, touch, water and injury. They are
also extremely small — a few millionths of a volt — which is why they are
usually invisible to ordinary measuring equipment. The mains hum that
surrounds us in any building is thousands of times louder.

This node exists to hear them anyway. Two medical needle electrodes are
placed in the plant. The node measures the difference in voltage between
them, ten times a second, and broadcasts each reading by radio to a nearby
computer, where the data is recorded.

It is designed to be left alone. Once it is closed, it runs from a single
5 V supply and needs no attention for the length of an installation.

## Two separate islands

The most important decision in the design is invisible from the outside: the
board is divided into **two electrically separate halves**, and no wire
crosses between them.

The left half is connected to the mains supply through its power adapter.
The right half — the one holding the measurement circuitry, and therefore
the one connected to the plant — floats entirely free of it. Energy reaches
it through a miniature transformer sealed inside an isolated DC-DC
converter. The control signals reach it through further transformers,
smaller still, sealed inside a digital isolator. In both cases the crossing
is made by magnetic field, across 5.3 mm of insulating plastic.

This buys two things at once. The obvious one is safety. The less obvious
one matters more for the measurement: the electrical noise of the building
never reaches the electrodes, because there is no conductive path for it to
travel along.

## How one measurement travels

The signal picked up at the needles enters the board through two touch-proof
sockets and passes first through a passive filter, which removes everything
faster than about 8 Hz — the mains hum included — while leaving the slow
movements of plant activity untouched. Four low-leakage clamp diodes stand
guard against static discharge.

The filtered signal reaches the analogue-to-digital converter, which
resolves it to a fraction of a microvolt. When a conversion is ready, the
converter raises a flag; that flag crosses the isolation barrier, the
microcontroller reads the result back across the same barrier, and the value
goes out over the radio. Ten times a second, for as long as the node is
powered.

## The analogue front end

The input network is a differential low-pass filter built around two 100 kΩ
metal-film resistors matched to 0.1 %, a 100 nF C0G capacitor across the
pair, and two 1 nF C0G capacitors to the isolated ground.

The ratio between the differential and common-mode capacitors is what sets
the rejection of mains interference, so both the dielectric and the
tolerance are specified rather than left to chance: C0G throughout, because
X7R and X5R dielectrics are piezoelectric and would turn mechanical
vibration into signal, and ±1 % on the shunt pair, because their mismatch —
not the resistors' — is the limiting term.

Simulated performance of the network:

| | |
|---|---|
| Differential corner frequency | 7.92 Hz |
| Common-mode rejection at 50 Hz | 79.3 dB |
| Thermal noise, 0.01–10 Hz | 0.18 µV RMS |

Conversion is handled by a Texas Instruments ADS1262, a 32-bit delta-sigma
converter with an integrated programmable-gain amplifier and reference,
carried on an Olimex BB-ADS1262 breakout board. The converter offers ten
input channels; this revision wires one differential pair to the front
panel, with the remaining channels brought out on the connector for a
multi-pair version.

## Power architecture

A single 5 V barrel jack feeds the whole instrument. Reverse polarity is
blocked by a P-channel MOSFET in the supply line rather than a series
diode — no forward drop, and nothing reaches the board at all if the adapter
is wired the wrong way round. A resettable PTC fuse follows.

On the isolated side, the converter's raw 12 V output is cleaned in two
stages. An **LT3045** ultra-low-noise LDO produces the 5.00 V that powers
the converter's analogue section; it is the quietest component in the
signal chain and the reason the breakout board's own switching regulator is
disabled during assembly. An **MCP1703** then derives the 3.3 V used by the
converter's digital section and by the isolated side of the digital
isolator.

The two 3.3 V rails on the board — one from the microcontroller module, one
from the MCP1703 — share a value but nothing else. They belong to different
islands, as do their grounds.

## Digital isolation

Six SPI and control lines cross the barrier through an **ADuM3151**
iCoupler: clock, data in both directions, chip select, start and
power-down. Each line has its own channel, with internal glitch filtering.
The isolated DC-DC converter was selected for low barrier capacitance
(20–33 pF), since that capacitance is the one remaining path by which
common-mode disturbance could couple across.

The board itself is four layers, 120 × 90 mm, with two independent ground
planes — one per island — and a routing keep-out running the length of the
barrier. Isolated SPI traces are held clear of the analogue inputs
throughout.

## Enclosure

The housing is printed in Ledo 6060 resin by SLA, in two parts, 140 × 106 ×
36 mm. It seals on a 1.5 mm silicone cord seated in a groove that follows
the full perimeter, and breathes through a membrane vent, so that
temperature swings do not pump damp air past the seal. Four brass M3 inserts
are bonded into the base. The electrode sockets are Stäubli MLB1,5-R
touch-proof terminals to DIN 42802 — the same standard used by clinical EEG
and EMG equipment, which makes the node directly compatible with
off-the-shelf disposable subdermal needle electrodes.

The case can stand on the ground or hang from two keyhole slots on a wall.

## Verification

The design was checked before fabrication rather than after: electrical
rules clean, design rules clean with all nets routed, every power pin
cross-checked against its manufacturer's datasheet, the mating geometry of
both plug-in modules verified against the manufacturers' own CAD files, and
the protection circuit and input filter confirmed in SPICE. Component
clearances were tested against the enclosure geometry as a solid model.

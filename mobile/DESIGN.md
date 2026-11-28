---
name: SpendPause mobile
description: A quiet mobile ledger with a clear balance and a pause before purchase.
colors:
  primary: "#087746"
  on-primary: "#FFFFFF"
  primary-container: "#E4F0E8"
  balance: "#0C4935"
  balance-caption: "#DDF4E8"
  paper: "#F5F4EF"
  surface: "#FFFEFC"
  ink: "#0A2228"
  muted: "#50615B"
  divider: "#DDE4DD"
  dark-primary: "#79D6A4"
  dark-on-primary: "#09291A"
  dark-primary-container: "#233F30"
  night: "#101614"
  dark-surface: "#1A231F"
  dark-ink: "#F1F5F0"
  dark-muted: "#B7C5BC"
  dark-divider: "#37473F"
typography:
  display:
    fontSize: "44px"
    fontWeight: 700
    letterSpacing: "-1.5px"
    lineHeight: 1.12
    fontFeature: "tnum"
  headline:
    fontSize: "34px"
    fontWeight: 700
    letterSpacing: "-0.9px"
    lineHeight: 1.12
  title:
    fontWeight: 700
    letterSpacing: "-0.4px"
  body:
    lineHeight: 1.35
  label:
    fontWeight: 600
rounded:
  icon: "10px"
  control: "14px"
  card: "16px"
  balance: "24px"
spacing:
  control-gap: "8px"
  page-inset: "20px"
  page-top: "12px"
  page-bottom: "32px"
components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    typography: "{typography.label}"
    rounded: "{rounded.control}"
    padding: "12px 15px"
  button-tonal:
    backgroundColor: "{colors.primary-container}"
    textColor: "{colors.primary}"
    typography: "{typography.label}"
    rounded: "{rounded.control}"
    padding: "12px 15px"
  button-outlined:
    textColor: "{colors.primary}"
    typography: "{typography.label}"
    rounded: "{rounded.control}"
    padding: "12px 14px"
  field:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    rounded: "{rounded.control}"
    padding: "15px 16px"
  card:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    rounded: "{rounded.card}"
  balance-card:
    backgroundColor: "{colors.balance}"
    textColor: "{colors.on-primary}"
    typography: "{typography.display}"
    rounded: "{rounded.balance}"
    padding: "20px 22px"
  navigation:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.muted}"
---

# Design System: SpendPause mobile

## Overview

**Creative North Star: "A quiet ledger"**

SpendPause pairs warm surfaces and blue-black type with the ink-and-green card-and-pause mark from the submission banner. Large numbers and a defined hierarchy keep daily spending information easy to scan. Platform navigation and system text scaling carry that clarity into deeper screens.

The Flutter widget-runner previews evidence layout, including dark appearance and larger text. The icon and launch screen are configured for Android and iOS. Device captures are outside the available evidence.

**Key Characteristics:**

- One clear balance surface with the pause mark echoed in clipped curves.
- Tonal groups and dividers separate financial data from actions.
- Brief transitions preserve meaning with system reduced motion enabled.

## Colors

### Primary

- **SpendPause green** fills the primary action and marks active controls in light appearance. Seafoam takes that role in dark appearance.
- **Forest and mint** pair in the balance card. White carries the main figure and mint carries its context.
- **Soft green** fills tonal buttons, selected navigation indicators, and row icons.

### Neutral

- **Paper and ink** are the warm canvas and blue-black foreground. Near-white surfaces mark grouped content.
- **Night and dark ink** switch the canvas and foreground in dark appearance. Dark groups, muted labels, and dividers each have separate tones.

**The Status Color Rule.** Use semantic theme roles for feedback and urgency so the message stays readable in both appearances.

## Typography

SpendPause inherits Flutter's platform typography. The preview runner uses substitutes, so its glyphs are illustrative.

- **Display** uses 44 logical pixels at weight 700 for the balance. Tabular figures give changing totals a stable rhythm.
- **Headline** uses 34 logical pixels at weight 700 for screen titles.
- **Title** uses weight 700 for section headings and weight 600 for rows.
- **Body** uses the inherited sizes at 1.35 line height. **Labels** use weight 600 for primary controls.

## Layout

Primary screens sit within a safe-area column, with 20 logical pixels at the sides, 12 at the top, and 32 below scrollable content. Tab content caps at 680 logical pixels and forms at 600. At 760 logical pixels of window width, the bottom navigation turns into a rail. The overview action pair stacks when its content is narrower than 326 logical pixels or the scaled 14-point label exceeds 17 logical pixels.

## Elevation & Depth

The shared card, app bar, and Android navigation bar rest at zero elevation. Their differing surface tones and hairline dividers create separation. Keep that hierarchy in dark appearance.

## Shapes

Buttons and inputs share 14 logical pixel corners. Groups have 16, the balance card clips its rings at 24, and row icon backgrounds use 10. Restraint in the corner scale helps the balance panel stand apart.

## Components

### Buttons and fields

Use filled green for the priority action, soft green for a companion action, and an outline for lower-priority actions. Filled, outlined, and text button styles use a shared 48 by 48 logical pixel minimum size. Fields sit on the group surface with a divider border at rest and a two-pixel tint border on focus.

### Status chips

Read-only chips label muted metadata such as receipt provenance, purchase-check inference, opt-in online search, and paused-item state. They inherit the platform's Material chip treatment.

### Grouped rows and balance

Give related ledger rows one shared surface with dividers. The forest balance card uses a large left-aligned figure, soft mint supporting labels, and cropped rings at its right edge. Balance changes fade in place.

### Navigation and motion

Compact iOS uses a Cupertino tab bar and compact Android uses the themed Material navigation bar. Both make the active destination green. Android makes room at increased text sizes by showing only the selected label while retaining all destinations. Tabs and balance changes use a 220 ms enter and 120 ms reverse transition. Setup adds a small offset, and purchase results fade and rise over 240 ms. Platform reduced motion removes those custom effects.

### Brand assets

The app header renders the original card-and-pause silhouette alongside a two-tone wordmark. The asset generator traces that same mark for Android's legacy and adaptive launcher icons, and for the iOS app icon and light and dark launch images. Android launch resources also provide light and dark backgrounds.

## Do's and Don'ts

- **Do** pair the original mark with ink and green in a light or dark treatment that preserves its silhouette.
- **Do** group related rows and use labeled, platform-appropriate navigation.
- **Do** keep the meaning of state changes intact with reduced motion.

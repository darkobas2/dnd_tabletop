# Attribution

This work includes material taken from the System Reference Document 5.1 (“SRD 5.1”) by Wizards of the Coast LLC and available at https://dnd.wizards.com/resources/systems-reference-document. The SRD 5.1 is licensed under the Creative Commons Attribution 4.0 International License available at https://creativecommons.org/licenses/by/4.0/legalcode.

## Changes

The SRD material in this folder was reformatted into JSON and adapted: rules text was split into records, class tables were turned into numbers, and structured fields (spell areas, saving throws, dice, resources and level-up choices) were derived from the text or added by hand. Monster stat blocks were read from the SRD PDF and split into fields, with attack bonuses, damage, saving throws and areas derived from their text.

## Data sources

The SRD text and numbers were taken from these datasets at pinned commits and checked against the official SRD PDF tables:

- 5e-database (https://github.com/5e-bits/5e-srd-api/tree/e6edf9a51fad4b59a7e9561fad6c15232caed214/packages/5e-database), 2014 classes, levels, features, subclasses, spells, races, background and feat; its monsters check the stat blocks read from the SRD PDF.
- Foundry VTT dnd5e system (https://github.com/foundryvtt/dnd5e/tree/7bfb3f1c03e107bf65942151ef08d50ddb01ba8a), spell areas, saving throws, attack types and damage/healing dice (items marked CC-BY-4.0).

The monster stat blocks (monsters.json) were read from the official SRD PDF (https://media.wizards.com/2023/downloads/dnd/SRD_CC_v5.1.pdf, SHA-256 2504d2a0abb0a4d491a939be4f17910a2dde0312570ab8d208080225ccf0a1f0).

The datasets' licence notices are in THIRD_PARTY_NOTICES.

The weapons table (weapons.json) was entered by hand from the SRD's Weapons table: damage, properties, ranges.

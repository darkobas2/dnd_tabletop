# Attribution

This work includes material from the System Reference Document 5.2.1 (“SRD 5.2.1”) by Wizards of the Coast LLC, available at https://www.dndbeyond.com/srd. The SRD 5.2.1 is licensed under the Creative Commons Attribution 4.0 International License, available at https://creativecommons.org/licenses/by/4.0/legalcode.

## Changes

The SRD material in this folder was reformatted into JSON and adapted: rules text was split into records, class tables were turned into numbers, and structured fields (spell areas, saving throws, dice, resources and level-up choices) were derived from the text or added by hand. Monster stat blocks were read from the SRD PDF and split into fields, with attack bonuses, damage, saving throws and areas derived from their text.

## Data sources

The SRD text and numbers were taken from these datasets at pinned commits and checked against the official SRD PDF tables:

- Open5e API (https://github.com/open5e/open5e-api/tree/91971c14227bf095d036bb97570ee007d54e8c8b), srd-2024 classes, class tables, features, spells, species, backgrounds and feats; its creatures check the monster stat blocks read from the SRD PDF.
- Foundry VTT dnd5e system (https://github.com/foundryvtt/dnd5e/tree/7bfb3f1c03e107bf65942151ef08d50ddb01ba8a), spell areas, saving throws, attack types and damage/healing dice (items marked CC-BY-4.0).

The monster stat blocks (monsters.json) were read from the official SRD PDF (https://media.dndbeyond.com/compendium-images/srd/5.2/SRD_CC_v5.2.1.pdf, SHA-256 8974902d109d6e63672d7c490bde9ccf052410503d9cfa768237154fbc5e3d87).

The datasets' licence notices are in THIRD_PARTY_NOTICES.

The weapons table (weapons.json) was entered by hand from the SRD's Weapons table: damage, properties, ranges and mastery properties.

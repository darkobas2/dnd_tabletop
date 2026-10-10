"""Pinned upstream sources. Only these exact commits and files are ever fetched."""

SRD_5E_API = {
    "name": "5e-database",
    "repo": "5e-bits/5e-srd-api",
    "commit": "e6edf9a51fad4b59a7e9561fad6c15232caed214",
    "license": "MIT",
    "license_file": "packages/5e-database/LICENSE.md",
    "url": "https://github.com/5e-bits/5e-srd-api/tree/e6edf9a51fad4b59a7e9561fad6c15232caed214/packages/5e-database",
}

OPEN5E = {
    "name": "Open5e API",
    "repo": "open5e/open5e-api",
    "commit": "91971c14227bf095d036bb97570ee007d54e8c8b",
    "license": "Modified MIT (SRD content and artwork excluded)",
    "license_file": "LICENSE.md",
    "url": "https://github.com/open5e/open5e-api/tree/91971c14227bf095d036bb97570ee007d54e8c8b",
}

FOUNDRY = {
    "name": "Foundry VTT dnd5e system",
    "repo": "foundryvtt/dnd5e",
    "commit": "7bfb3f1c03e107bf65942151ef08d50ddb01ba8a",
    "license": "MIT",
    "license_file": "LICENSE.txt",
    "url": "https://github.com/foundryvtt/dnd5e/tree/7bfb3f1c03e107bf65942151ef08d50ddb01ba8a",
    # Item YAML only; icons and other assets are never fetched.
    "sparse": ["packs/_source/spells24", "packs/_source/spells"],
}

DB_2014 = "packages/5e-database/src/2014/en/"
O5_2024 = "data/v2/wizards-of-the-coast/srd-2024/"

# path -> sha256 of the file at the pinned commit
FILES = {
    SRD_5E_API["repo"]: {
        SRD_5E_API["license_file"]: "86271294069a91d9f43d9e902d9710719998fe8dd040d607737c85617617baa9",
        DB_2014 + "5e-SRD-Classes.json": "2c2795733d45db10758f1c62cad28ffdb1e44159d49a0669bd2dcd606ab6fcfc",
        DB_2014 + "5e-SRD-Levels.json": "ea6a58268f26f8536d049bd8cb45630280188cd07d2be8b46e0e4cbe5a44feeb",
        DB_2014 + "5e-SRD-Features.json": "fd20a2a5c27996eb66c023053b1629d93dac2d1d108e5d81dfc53ddf0d6ad93c",
        DB_2014 + "5e-SRD-Subclasses.json": "b3502390228ffd15c9043f6b5f25d365a9935e12056debccc2e2749e3d6c3ab1",
        DB_2014 + "5e-SRD-Spells.json": "abebe7d860ec32985b804e087ecd3986145b1b772fa0c2e43cce9964b382f2ae",
        DB_2014 + "5e-SRD-Races.json": "75e6e99c318162e229f825d79f1be0c06abe38f37d14eeea54ce32d94d051245",
        DB_2014 + "5e-SRD-Subraces.json": "13f6917a7f52a42ba48e7daf0464bcdf1c6ffb2efaf9a0ec8d8de523789dedb8",
        DB_2014 + "5e-SRD-Traits.json": "76943cc30d9d08ad3720524f81f4a1ea715439c3e59191644c4a207d4ae5fcd5",
        DB_2014 + "5e-SRD-Feats.json": "77ec1eeab03643714250c617ee54f558ff6600a12d25fc17ae709a1bc9513482",
        DB_2014 + "5e-SRD-Backgrounds.json": "f98c556f1b842c2570058cd071b7c20743290358559a1f46140dbedf36f418aa",
        DB_2014 + "5e-SRD-Monsters.json": "51edf634e1a9abefa259895b0799e22a788606df56f56e03fe24e130c76c2000",
    },
    OPEN5E["repo"]: {
        OPEN5E["license_file"]: "c6e984d4409db4472b29fedf1afe712f91d2ba3693fc3f2fcddccab1f95631f0",
        O5_2024 + "Document.json": "c9a85da12a2a90cf272f35f061f7ec60adf52f501312c45ee59fb17890611b1a",
        O5_2024 + "CharacterClass.json": "17a6be1d4bd783dce17b2f6fb5646562fa90a4590b7dd9d254b7ef8e1c56b4e1",
        O5_2024 + "ClassFeature.json": "3e2b21d79e327ae8d2ec3afc3af5c92e0c62dee89dba58c19566ecf41534cf57",
        O5_2024 + "ClassFeatureItem.json": "4796aebbf67ef5ce478461bcc395ef9bf4388ee06a3020807d4210001fdfdc64",
        O5_2024 + "Spell.json": "ba87b7bd39fb57a2e2121a2d0f88bd23c731df9f90358ac8201f985e1702df4a",
        O5_2024 + "SpellCastingOption.json": "3104db8c53c558cb5059caa7eacb4becc8a104b9706f534f5d42271e1b804153",
        O5_2024 + "Species.json": "1330e8f5220f41773dadb231adcb109f223b79e25fd5be26952300364a0d90ca",
        O5_2024 + "SpeciesTrait.json": "8e27011b56c2bacd2cf8cf4d707afd9d083ca9895d4ca043762c38702cf0d0c0",
        O5_2024 + "Background.json": "2e55d2f849487104f597a24b35db2a11d6f9ed04e50c3fe213775ba32bf8bcac",
        O5_2024 + "BackgroundBenefit.json": "43d84260fd436d481bc317b37fe7e826930bae3eb6b772959701da0381108d23",
        O5_2024 + "Feat.json": "aabbd7864a90051c2298bfdda8e58675efe9f0944de9fb2cf5c4ac3113d3ebea",
        O5_2024 + "FeatBenefit.json": "e294da40babae3c00683a8a0c43a2d04f51ba836bc3de18e2f74a297324915d1",
        O5_2024 + "Creature.json": "1d0a4980f816390865b93894813bed9fd22a8104b579946c20fb9664510b9009",
        O5_2024 + "CreatureAction.json": "28c82fabbf6b5cb83d9eb6ccb5b73dbb31ccdda131e77cafd0aafa0422024867",
        O5_2024 + "CreatureTrait.json": "f9ad51a72a47a8ac9798694c34b422bfcd7e109917482ea25d884e4cf840223d",
    },
    FOUNDRY["repo"]: {
        FOUNDRY["license_file"]: "bd846b9ef9f17198de6278678eb2e848734141182dc193e9c7bcff3985fe2b26",
    },
}

SRD_PDFS = {
    "srd-5.2.1": {
        "url": "https://media.dndbeyond.com/compendium-images/srd/5.2/SRD_CC_v5.2.1.pdf",
        "sha256": "8974902d109d6e63672d7c490bde9ccf052410503d9cfa768237154fbc5e3d87",
        "file": "SRD_CC_v5.2.1.pdf",
        "attribution": "This work includes material from the System Reference Document 5.2.1 (“SRD 5.2.1”) by Wizards of "
                       "the Coast LLC, available at https://www.dndbeyond.com/srd. The SRD 5.2.1 is licensed under the Creative "
                       "Commons Attribution 4.0 International License, available at https://creativecommons.org/licenses/by/4.0/legalcode.",
    },
    "srd-5.1": {
        "url": "https://media.wizards.com/2023/downloads/dnd/SRD_CC_v5.1.pdf",
        "sha256": "2504d2a0abb0a4d491a939be4f17910a2dde0312570ab8d208080225ccf0a1f0",
        "file": "SRD_CC_v5.1.pdf",
        "attribution": "This work includes material taken from the System Reference Document 5.1 (“SRD 5.1”) by Wizards of "
                       "the Coast LLC and available at https://dnd.wizards.com/resources/systems-reference-document. The SRD 5.1 is "
                       "licensed under the Creative Commons Attribution 4.0 International License available at "
                       "https://creativecommons.org/licenses/by/4.0/legalcode.",
    },
}


def source_by_repo(repo):
    for s in (SRD_5E_API, OPEN5E, FOUNDRY):
        if s["repo"] == repo:
            return s
    raise KeyError(repo)

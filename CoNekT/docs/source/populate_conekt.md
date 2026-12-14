# CoNekT Grasses Data Population Guide

The recommended way to populate the database is the pipeline script
`CoNekT/scripts/populate_conekt_grasses.sh`, described in the repository
`README.md` (section *Populating the Database*). It runs all the steps below in the right
order, checks the database after each step and can resume from a failed step (`--from STEP`).

To add a species to a populated database, use `populate_conekt_grasses.sh --add-species`
(section *Adding New Data* of the `README.md`).

This page shows how to run each script individually, for development or debugging. Before running a
script on a populated database, check what it does when its data is already there:

| Scripts | When run again |
|---------|----------------|
| `add_functional_data.py`, `add_ontologies.py`, `add_trs.py --tr_families` | Delete their table and load it again, which also removes the links from every species to it |
| `add_interproscan.py`, `add_go.py`, `add_cazymes.py`, `calculate_clusters.py` | Add the same data again (duplicates) |
| `add_species.py`, `add_expression_data.py` | Skip what is already in the database (they do not update it) |
| `add_network.py`, `add_te_classes.py`, `add_tedistills.py` | Stop with an error if the method already exists |
| `add_gene_descriptions.py`, `calculate_specificities.py`, `add_trs.py --tr_associations`, `add_gene_families.py`, `update_counts.py` | Safe: they update, replace or add only what is missing |

## Prerequisites

* MariaDB and `CoNekT/config.py` configured, and the tables created with `flask initdb`
  ([Database setup](conekt_grasses_mariadb.md)).
* The project virtual environment active. The population scripts use the **same** environment as
  the web application:

```bash
source CoNekT/bin/activate
```

All scripts accept `--help`. They share the database and logging options, which can be kept in a
shell variable:

```bash
DBA="--db_admin conekt_grasses_admin --db_name conekt_grasses_db --db_password YOUR_DB_PASSWORD --logdir logs_populate"
D=/path/to/data          # your data directory
S=CoNekT/scripts         # scripts directory
```

## 1. Reference data (once per database)

Functional data — InterPro, Gene Ontology and CAZy families:

```bash
$S/add/add_functional_data.py $DBA \
  --interpro_xml "$D/Functional Data/interpro.xml" \
  --gene_ontology_obo "$D/Functional Data/go.obo" \
  --cazyme "$D/Functional Data/CAZyDB.08062022.fam-activities.txt"
```

Ontologies — Plant Ontology and PECO, **in OBO format**
(`http://purl.obolibrary.org/obo/po.obo`, `http://purl.obolibrary.org/obo/peco.obo`):

```bash
$S/add/add_ontologies.py $DBA --plant_ontology $D/Ontology/po.obo --plant_e_c_ontology $D/Ontology/peco.obo
```

Optional: transcription regulator families and TE classes:

```bash
$S/add/add_trs.py $DBA --tr_families "$D/Functional Data/TRs/RulesFull_Jennifer_JEIN_05122024.txt"
$S/add/add_te_classes.py $DBA --te_classes "$D/Transposable Elements/TE_Classes.tsv" --description "TE Classes v0.4"
```

These scripts load data shared by all species. `add_functional_data.py`, `add_ontologies.py` and
`add_trs.py --tr_families` empty their tables before inserting: on a populated database, this also
removes the annotations of every species. Run them only on an empty database.

## 2. Species

`info_species.tsv` is tab-separated with 5 columns (`Species_name`, `Code`, `Source`,
`Genome_Transcriptome_version`, `DOI`); the older 7-column format is also accepted. FASTA files are
read from `<species_dir>/<CODE>/<CODE>_cds.fa` and `<CODE>_rnas.fa`
(and `<CODE>_te_copies.fa`, if present).

```bash
$S/add/add_species.py $DBA --input_table $D/Species/info_species.tsv --species_dir $D/Species
```

## 3. Per-species annotation

```bash
C=Sit; P=$D/Species/$C
$S/add/add_gene_descriptions.py $DBA --species_code $C --gene_descriptions $P/${C}_cds_description.txt
$S/add/add_interproscan.py      $DBA --species_code $C --interproscan_tsv $P/${C}_interproscan.tsv
$S/add/add_go.py                $DBA --species_code $C --go_tsv $P/${C}_go.txt --annotation_source "GOs from InterProScan"
$S/add/add_cazymes.py           $DBA --species_code $C --cazyme_tsv $P/${C}_cazymes.txt
$S/add/add_trs.py               $DBA --species_code $C --tr_associations $P/${C}_list_TFs_OTRs_Orphans_Domains.txt   # optional
```

`add_interproscan.py` expects an uncompressed TSV (`gunzip -c file.tsv.gz > file.tsv`).

## 4. Expression

See the README for the format of the annotation file (9 or 10 columns; `Replicate` must be an
integer; `PO_anatomy` is required; PO/PECO terms must exist in the loaded ontologies).

```bash
$S/add/add_expression_data.py $DBA --species_code $C \
  --expression_matrix $P/${C}_expression_matrix.txt --sample_annotation $P/${C}_expression_annotation.txt
$S/build/calculate_specificities.py $DBA --species_code $C
```

`calculate_specificities.py` uses `scipy` for its default (fuzzy) method; it is included in
`requirements.txt`.

## 5. Co-expression networks and clusters

```bash
$S/add/add_network.py $DBA --species_code $C --network $P/${C}_network.txt --description "My network"
ID=$(mariadb -N -u conekt_grasses_admin -p conekt_grasses_db -e "SELECT id FROM expression_network_methods WHERE description='My network'")
$S/build/calculate_clusters.py $DBA --network_method_id $ID --description "My network clusters"
```

## 6. Gene families and TEdistills

`add_gene_families.py` only creates families with at least one gene loaded in the database
(`--include-empty` creates all of them) and only links genes that have no family of that method yet,
so it can be run again after adding a species. The species must be in the `Orthogroups.txt` file; if
OrthoFinder is run again, use a new `--description`, as the orthogroup numbers change.

```bash
$S/add/add_gene_families.py $DBA --orthogroups "$D/Comparative Genomics/Orthogroups.txt" --description "OrthoFinder Gene Families v0.3"
$S/add/add_tedistills.py $DBA --sequences "$D/Transposable Elements/distilledTE.flTE.iter56.fa" \
  --species_dir $D/Species --description "TEdistill Consense Sequences v0.4"     # optional
```

## 7. Update counts

Always run this last, after adding or changing data:

```bash
$S/build/update_counts.py $DBA
```

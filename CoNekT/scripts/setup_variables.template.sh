# shellcheck shell=bash disable=SC2034
# =============================================================================
# CoNekT Grasses - configuration for populate_conekt_grasses.sh
#
# Copy this file to 'setup_variables.sh' (same directory) and edit it:
#
#     cp setup_variables.template.sh setup_variables.sh
#
# 'setup_variables.sh' is listed in .gitignore: it holds your database password
# and local paths, so it must never be committed.
# =============================================================================


# ==================== Database Credentials ====================
# Must match the user/database created in MariaDB and the URI in CoNekT/config.py
DB_ADMIN=conekt_grasses_admin
DB_NAME=conekt_grasses_db
DB_PASSWORD='change_me'          # keep the single quotes if the password has special characters


# ==================== Directory Paths ====================
# Root of the cloned repository (the folder that contains README.md)
BASE_DIR=/path/to/conekt_grasses

# Root of your input data
DATA_DIR=/path/to/data

# Sub-directories of DATA_DIR. Adjust the names to your data layout.
# (Older data sets use 'FunctionalData' and 'ComparativeGenomics', without spaces.)
SPECIES_DIR="$DATA_DIR/Species"
FUNCTIONAL_DIR="$DATA_DIR/Functional Data"
COMPARATIVE_DIR="$DATA_DIR/Comparative Genomics"
ONTOLOGY_DIR="$DATA_DIR/Ontology"
TE_DIR="$DATA_DIR/Transposable Elements"

# Where the populate scripts write their log files
LOG_DIR="$BASE_DIR/CoNekT/scripts/add/logs_populate"


# ==================== Input Files ====================
# Required
INTERPRO_XML="$FUNCTIONAL_DIR/interpro.xml"
GO_OBO="$FUNCTIONAL_DIR/go.obo"
CAZY_FAMILIES="$FUNCTIONAL_DIR/CAZyDB.08062022.fam-activities.txt"
PO_OBO="$ONTOLOGY_DIR/po.obo"            # http://purl.obolibrary.org/obo/po.obo
PECO_OBO="$ONTOLOGY_DIR/peco.obo"        # http://purl.obolibrary.org/obo/peco.obo
SPECIES_TABLE="$SPECIES_DIR/info_species.tsv"

# Optional: the corresponding step is skipped (with a warning) if the file does not exist
ORTHOGROUPS="$COMPARATIVE_DIR/Orthogroups.txt"
TR_FAMILIES="$FUNCTIONAL_DIR/TRs/RulesFull_Jennifer_JEIN_05122024.txt"
TE_CLASSES="$TE_DIR/TE_Classes.tsv"
TEDISTILL_FASTA="$TE_DIR/distilledTE.flTE.iter56.fa"


# ==================== Species ====================
# Species codes to load. Each code must match:
#   - the 'Code' column of SPECIES_TABLE (rows of other species are ignored)
#   - a sub-directory of SPECIES_DIR, whose files are named <CODE>_<type>, e.g. Osa/Osa_cds.fa
SPECIES_ARRAY=( Bdi Osa Sbi Sit Svi Zma )


# ==================== Co-expression Networks ====================
# One entry per network, fields separated by '|':
#   "SPECIES_CODE|network file|network description|clusters description"
# Networks whose file does not exist are skipped with a warning.
# Leave the list empty to skip networks and clusters:  NETWORKS=()
NETWORKS=(
  "Osa|$SPECIES_DIR/Osa/Osa_PRJNA190188_network.txt|Rice network (PRJNA190188, leaf sections)|Rice coexpression clusters (PRJNA190188, leaf sections)"
  "Zma|$SPECIES_DIR/Zma/Zma_PRJNA551002_network.txt|Maize network (PRJNA551002, leaf sections)|Maize coexpression clusters (PRJNA551002, leaf sections)"
)


# ==================== Method Descriptions ====================
# How each method is labeled in the web interface
GENE_FAMILIES_DESCRIPTION="OrthoFinder Gene Families v0.3"
TE_CLASSES_DESCRIPTION="TE Classes v0.4"
TEDISTILL_DESCRIPTION="TEdistill Consense Sequences v0.4"


# ==================== Verbosity Settings ====================
# Detailed SQL output from the database layer (recommended: false)
DB_VERBOSE=false
# Detailed output from the Python populate scripts (recommended: true)
PY_VERBOSE=true

#!/usr/bin/env bash
# =============================================================================
# CoNekT Grasses - database population pipeline
#
# Usage:
#   ./populate_conekt_grasses.sh [--config FILE] [--add-species] [--from STEP] [--only STEP]
#                                [--force] [--verbose] [--list]
#
# Configuration is read from 'setup_variables.sh' in this directory
# (copy it from 'setup_variables.template.sh'), or from the file given with --config.
#
#   (no option)    full load of an empty database, starting with 'initdb'
#   --add-species  add the species in SPECIES_ARRAY (and the networks in NETWORKS)
#                  to a populated database: runs only the per-species steps
#   --from STEP    start at STEP (e.g. to resume after an error)
#   --only STEP    run a single step
#   --force        allow steps that erase data (initdb, functional, ontologies,
#                  tr_families) on a database that already has species
#
# The screen shows each step, its progress and record counts; the full output of
# each step goes to $LOG_DIR/pipeline_<step>.log (--verbose also shows it on screen).
# The pipeline stops at the first error and tells you which step failed.
# After fixing the problem, resume with:  --from <failed step>
# =============================================================================

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/setup_variables.sh"
FROM_STEP=""
ONLY_STEP=""
ADD_SPECIES=false
FORCE=false
VERBOSE=false

# Ordered list of steps. Each one is implemented by a step_<name> function below.
STEPS=(
  initdb        # create tables (flask initdb)
  functional    # InterPro, GO and CAZy reference data
  ontologies    # Plant Ontology (PO) and Plant Experimental Conditions Ontology (PECO)
  tr_families   # transcription regulator families              (optional)
  te_classes    # transposable element classes                  (optional)
  species       # species and their sequences (CDS, RNA, TE copies)
  descriptions  # gene descriptions                             (per species)
  interproscan  # InterProScan domains                          (per species)
  go            # GO annotation                                 (per species)
  cazymes       # CAZyme annotation                             (per species)
  trs           # gene-to-TR associations                       (per species, optional)
  expression    # expression profiles                           (per species)
  te_expression # TE expression profiles                        (per species, optional)
  specificity   # expression specificity                        (species with profiles)
  networks      # co-expression networks                        (NETWORKS list)
  families      # gene families (OrthoFinder)                   (optional)
  tedistills    # TEdistill consensus sequences                 (optional)
  clusters      # co-expression clusters (HCCA)                 (NETWORKS list)
  counts        # update counters shown in the web interface
)

# Steps run by --add-species: they only add data of the species in SPECIES_ARRAY
# (or of the networks in NETWORKS), and are safe on a populated database.
ADD_SPECIES_STEPS=(species descriptions interproscan go cazymes trs expression te_expression
                   specificity networks families clusters counts)

# Steps that erase existing data: initdb re-creates the tables, and the others
# delete their table before loading it again (which also removes the links to it).
DESTRUCTIVE_STEPS=(initdb functional ontologies tr_families)

# ----------------------------------------------------------------------------- helpers

usage() {
  sed -n '3,22p' "$0" | sed 's/^# \{0,1\}//'
  echo "Steps, in order:"
  printf '  %s\n' "${STEPS[@]}"
}

log_step() {
  echo
  echo "=============================================================================="
  echo "[$(date +'%Y-%m-%d %H:%M:%S')] STEP $STEP_NUM/${#RUN_STEPS[@]}: $1"
  echo "=============================================================================="
}

info() { echo "  -> $*"; }
warn() { echo "  ⚠️  WARNING: $*"; }
fail() { echo "  ❌ ERROR: $*" >&2; exit 1; }

fmt_time() { printf '%02d:%02d:%02d' $(( $1 / 3600 )) $(( $1 % 3600 / 60 )) $(( $1 % 60 )); }

# Last progress message written to a log (handles '\r' progress bars), shortened
last_log_line() {
  tail -c 2000 "$1" 2>/dev/null | tr '\r' '\n' | grep -v '^\s*$' | tail -1 \
    | sed -E 's/^[0-9-]+ [0-9:,]+ - [A-Z]+ - //' | cut -c1-70
}

# Runs one populate script. Its output goes to $LOG_DIR/pipeline_<step>.log while the
# screen shows elapsed time and the latest progress message. With --verbose the
# output is also shown on screen. On failure, the end of the log is printed.
CHILD_PID=""
run_py() {
  local name log t0=$SECONDS rc=0 last_report=0
  name=$(basename "$1")
  log="$LOG_DIR/pipeline_${CURRENT_STEP}.log"
  echo "===== $(date '+%F %T') $name ${*:2}" | sed -E 's/--db_password [^ ]+/--db_password ***/' >> "$log"
  info "running $name ..."
  if $VERBOSE; then
    "$@" 2>&1 | tee -a "$log" || rc=$?
  else
    "$@" >> "$log" 2>&1 &
    CHILD_PID=$!
    while kill -0 "$CHILD_PID" 2>/dev/null; do
      sleep 5
      if [ -t 1 ]; then
        printf '\r     ⏳ %s | %-70s' "$(fmt_time $(( SECONDS - t0 )))" "$(last_log_line "$log")"
      elif [ $(( SECONDS - last_report )) -ge 300 ]; then
        last_report=$SECONDS
        echo "     ⏳ still running ($(fmt_time $(( SECONDS - t0 )))): $(last_log_line "$log")"
      fi
    done
    wait "$CHILD_PID" || rc=$?
    CHILD_PID=""
    [ -t 1 ] && printf '\r%*s\r' 100 ''
  fi
  if [ $rc -ne 0 ]; then
    echo "  ❌ $name failed (exit code $rc). Last lines of $log:" >&2
    tail -n 25 "$log" | tr '\r' '\n' | tail -n 25 | sed 's/^/     | /' >&2
    return $rc
  fi
  info "$name finished in $(fmt_time $(( SECONDS - t0 )))"
}

# Runs a MariaDB query with the pipeline credentials (read from a private temporary
# file, so the password does not appear on the command line). No headers.
# MariaDB client: 'mariadb' (the 'mysql' name is deprecated in MariaDB 11+ and prints a
# warning on every call), or 'mysql' on older installations
MYSQL_CLIENT=$(command -v mariadb || command -v mysql || true)

db_query() {
  "$MYSQL_CLIENT" --defaults-extra-file="$MYSQL_CNF" -N -s -e "$1"
}

# Escapes a value for use inside a single-quoted SQL string
sql_escape() { printf '%s' "${1//\'/\'\'}"; }

# Fails the step if the query returns 0 (used after required steps)
require_rows() {
  local label="$1" sql="$2" n
  n=$(db_query "$sql")
  if [ -z "$n" ] || [ "$n" -eq 0 ]; then
    fail "$label: no records found in the database after this step."
  fi
  info "$label: $n"
}

# Only reports the count (used after optional steps)
report_rows() {
  local label="$1" sql="$2" n
  n=$(db_query "$sql")
  info "$label: ${n:-?}"
}

# Quoted, comma-separated species codes, for SQL IN (...)
species_sql_list() {
  local out="" c
  for c in "${SPECIES_ARRAY[@]}"; do out+="'$(sql_escape "$c")',"; done
  printf '%s' "${out%,}"
}

# Path of a per-species input file: $SPECIES_DIR/<CODE>/<CODE>_<suffix>
species_file() { echo "$SPECIES_DIR/$1/$1_$2"; }

# Reports, for each species in SPECIES_ARRAY, the rows of an association table
# (one with a sequence_id column) that belong to that species
report_species_assoc() {
  local label="$1" table="$2" c
  for c in "${SPECIES_ARRAY[@]}"; do
    report_rows "$label of $c" "SELECT COUNT(*) FROM $table x JOIN sequences q ON q.id = x.sequence_id
                                JOIN species s ON s.id = q.species_id WHERE s.code = '$(sql_escape "$c")'"
  done
}

# ----------------------------------------------------------------------------- steps

step_initdb() {
  [ -f "$BASE_DIR/CoNekT/config.py" ] || fail "CoNekT/config.py not found. Create it from config.template.py first."
  if ! grep -qE "^SQLALCHEMY_DATABASE_URI *=.*/${DB_NAME}['\"]" "$BASE_DIR/CoNekT/config.py"; then
    warn "CoNekT/config.py does not seem to point to database '$DB_NAME'. The web site and this pipeline must use the same database."
  fi
  (
    cd "$BASE_DIR/CoNekT"
    export FLASK_APP=run.py
    flask initdb > "$LOG_DIR/initdb.log" 2>&1 || { tail -20 "$LOG_DIR/initdb.log" >&2; exit 1; }
    # The migrations folder is versioned in the repository: never delete it.
    if [ ! -d migrations ]; then
      flask db init >> "$LOG_DIR/initdb.log" 2>&1
    fi
  )
  require_rows "Tables in '$DB_NAME'" \
    "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='$(sql_escape "$DB_NAME")'"
}

step_functional() {
  run_py "$SCRIPT_DIR/add/add_functional_data.py" "${COMMON_ARGS[@]}" \
    --interpro_xml "$INTERPRO_XML" --gene_ontology_obo "$GO_OBO" --cazyme "$CAZY_FAMILIES"
  require_rows "InterPro entries" "SELECT COUNT(*) FROM interpro"
  require_rows "GO terms"         "SELECT COUNT(*) FROM go"
  require_rows "CAZy families"    "SELECT COUNT(*) FROM cazyme"
}

step_ontologies() {
  run_py "$SCRIPT_DIR/add/add_ontologies.py" "${COMMON_ARGS[@]}" \
    --plant_ontology "$PO_OBO" --plant_e_c_ontology "$PECO_OBO"
  require_rows "PO terms"   "SELECT COUNT(*) FROM plant_ontology"
  require_rows "PECO terms" "SELECT COUNT(*) FROM plant_experimental_conditions_ontology"
}

step_tr_families() {
  if [ ! -f "$TR_FAMILIES" ]; then warn "TR families file not found ($TR_FAMILIES). Skipping."; return 0; fi
  run_py "$SCRIPT_DIR/add/add_trs.py" "${COMMON_ARGS[@]}" --tr_families "$TR_FAMILIES"
  report_rows "TR families" "SELECT COUNT(*) FROM transcription_regulator"
}

step_te_classes() {
  if [ ! -f "$TE_CLASSES" ]; then warn "TE classes file not found ($TE_CLASSES). Skipping."; return 0; fi
  run_py "$SCRIPT_DIR/add/add_te_classes.py" "${COMMON_ARGS[@]}" \
    --te_classes "$TE_CLASSES" --description "$TE_CLASSES_DESCRIPTION"
  report_rows "TE classes" "SELECT COUNT(*) FROM te_classes"
}

step_species() {
  # Load only the species listed in SPECIES_ARRAY (comment lines are kept)
  local table="$WORK_DIR/info_species.tsv" c
  awk -F'\t' -v codes=" ${SPECIES_ARRAY[*]} " '/^#/ || index(codes, " " $2 " ")' "$SPECIES_TABLE" > "$table"
  for c in "${SPECIES_ARRAY[@]}"; do
    awk -F'\t' -v c="$c" '!/^#/ && $2==c {f=1} END {exit !f}' "$table" \
      || fail "Species '$c' is in SPECIES_ARRAY but not in $SPECIES_TABLE (column 2, not commented)."
  done
  run_py "$SCRIPT_DIR/add/add_species.py" "${COMMON_ARGS[@]}" \
    --input_table "$table" --species_dir "$SPECIES_DIR"
  for c in "${SPECIES_ARRAY[@]}"; do
    require_rows "Protein coding sequences of $c" \
      "SELECT COUNT(*) FROM sequences q JOIN species s ON s.id=q.species_id WHERE s.code='$(sql_escape "$c")' AND q.type='protein_coding'"
    report_rows "RNA sequences of $c" \
      "SELECT COUNT(*) FROM sequences q JOIN species s ON s.id=q.species_id WHERE s.code='$(sql_escape "$c")' AND q.type='RNA'"
  done
}

# Generic per-species loop: <label> <file suffix> <script> <file option> [extra args...]
per_species() {
  local label="$1" suffix="$2" script="$3" opt="$4"; shift 4
  local c f first=true
  for c in "${SPECIES_ARRAY[@]}"; do
    f=$(species_file "$c" "$suffix")
    if [ ! -f "$f" ]; then warn "$label: $f not found. Skipping $c."; continue; fi
    info "$label: $c"
    run_py "$SCRIPT_DIR/$script" "${COMMON_ARGS[@]}" --species_code "$c" "$opt" "$f" --first_run "$first" "$@"
    first=false
  done
}

step_descriptions() {
  per_species "Gene descriptions" cds_description.txt add/add_gene_descriptions.py --gene_descriptions
  local c
  for c in "${SPECIES_ARRAY[@]}"; do
    report_rows "Genes with a description, $c" \
      "SELECT COUNT(*) FROM sequences q JOIN species s ON s.id=q.species_id
       WHERE s.code='$(sql_escape "$c")' AND q.description IS NOT NULL AND q.description <> ''"
  done
}

step_interproscan() {
  # Accepts the file names used by different data releases, compressed or not
  local c f cand tsv first=true
  for c in "${SPECIES_ARRAY[@]}"; do
    f=""
    for cand in "${c}_interproscan.tsv" "${c}_interproscan.tsv.gz" \
                "${c}.aa.nonStop.interpro.tsv" "${c}.aa.nonStop.interpro.tsv.gz"; do
      if [ -f "$SPECIES_DIR/$c/$cand" ]; then f="$SPECIES_DIR/$c/$cand"; break; fi
    done
    if [ -z "$f" ]; then
      warn "InterProScan file not found in $SPECIES_DIR/$c/ (${c}_interproscan.tsv[.gz] or ${c}.aa.nonStop.interpro.tsv[.gz]). Skipping $c."
      continue
    fi
    tsv="$f"
    if [[ "$f" == *.gz ]]; then
      tsv="$WORK_DIR/${c}_interproscan.tsv"      # decompressed copy; the original is untouched
      gunzip -c "$f" > "$tsv"
    fi
    info "InterProScan: $c ($(basename "$f"))"
    run_py "$SCRIPT_DIR/add/add_interproscan.py" "${COMMON_ARGS[@]}" \
      --species_code "$c" --interproscan_tsv "$tsv" --first_run "$first"
    first=false
    if [ "$tsv" != "$f" ]; then rm -f "$tsv"; fi
  done
  report_species_assoc "InterPro associations" sequence_interpro
}

step_go() {
  per_species "GO annotation" go.txt add/add_go.py --go_tsv --annotation_source "GOs from InterProScan"
  report_species_assoc "GO associations (including extended)" sequence_go
}

step_cazymes() {
  per_species "CAZyme annotation" cazymes.txt add/add_cazymes.py --cazyme_tsv
  report_species_assoc "CAZyme associations" sequence_cazyme
}

step_trs() {
  local c f cand first=true
  for c in "${SPECIES_ARRAY[@]}"; do
    f=""
    for cand in "${c}_list_TFs_OTRs_Orphans_Domains.txt" "${c}_list_TFs_OTRs_Orphans.txt"; do
      if [ -f "$SPECIES_DIR/$c/$cand" ]; then f="$SPECIES_DIR/$c/$cand"; break; fi
    done
    if [ -z "$f" ]; then
      warn "TR associations file not found in $SPECIES_DIR/$c/ (${c}_list_TFs_OTRs_Orphans_Domains.txt or ${c}_list_TFs_OTRs_Orphans.txt). Skipping $c."
      continue
    fi
    info "TR associations: $c"
    run_py "$SCRIPT_DIR/add/add_trs.py" "${COMMON_ARGS[@]}" --species_code "$c" --tr_associations "$f" --first_run "$first"
    first=false
  done
}

step_expression() {
  local c m a first=true
  for c in "${SPECIES_ARRAY[@]}"; do
    m=$(species_file "$c" expression_matrix.txt)
    a=$(species_file "$c" expression_annotation.txt)
    if [ ! -f "$m" ]; then warn "Expression matrix not found ($m). Skipping $c."; continue; fi
    [ -f "$a" ] || fail "Expression matrix found but annotation file is missing for $c: $a"
    info "Expression: $c"
    run_py "$SCRIPT_DIR/add/add_expression_data.py" "${COMMON_ARGS[@]}" \
      --species_code "$c" --expression_matrix "$m" --sample_annotation "$a" --first_run "$first"
    first=false
    require_rows "Expression profiles of $c" \
      "SELECT COUNT(*) FROM expression_profiles p JOIN species s ON s.id=p.species_id WHERE s.code='$(sql_escape "$c")'"
  done
}

step_te_expression() {
  local c m a
  for c in "${SPECIES_ARRAY[@]}"; do
    m=$(species_file "$c" te_expression_matrix.txt)
    a=$(species_file "$c" te_expression_annotation.txt)
    if [ ! -f "$m" ]; then warn "TE expression matrix not found ($m). Skipping $c."; continue; fi
    [ -f "$a" ] || fail "TE expression matrix found but annotation file is missing for $c: $a"
    info "TE expression: $c"
    run_py "$SCRIPT_DIR/add/add_expression_data.py" "${COMMON_ARGS[@]}" \
      --species_code "$c" --expression_matrix "$m" --sample_annotation "$a" --first_run false
  done
}

step_specificity() {
  # Species are taken from the database, so this step also works with --from
  local codes c first=true
  codes=$(db_query "SELECT DISTINCT s.code FROM species s JOIN expression_profiles p ON p.species_id=s.id
                    WHERE s.code IN ($(species_sql_list)) ORDER BY s.code")
  if [ -z "$codes" ]; then warn "No species with expression profiles. Skipping."; return 0; fi
  for c in $codes; do
    info "Specificity: $c"
    run_py "$SCRIPT_DIR/build/calculate_specificities.py" "${COMMON_ARGS[@]}" --species_code "$c" --first_run "$first"
    first=false
  done
  for c in $codes; do
    report_rows "Expression specificities of $c" \
      "SELECT COUNT(*) FROM expression_specificity e JOIN expression_specificity_method m ON m.id = e.method_id
       JOIN species s ON s.id = m.species_id WHERE s.code = '$(sql_escape "$c")'"
  done
}

# Id of the network method with the given description (latest one), empty if none
network_method_id() {
  db_query "SELECT id FROM expression_network_methods WHERE description='$(sql_escape "$1")' ORDER BY id DESC LIMIT 1"
}

step_networks() {
  local entry code file desc cdesc id first=true
  if [ ${#NETWORKS[@]} -eq 0 ]; then warn "NETWORKS is empty. Skipping."; return 0; fi
  for entry in "${NETWORKS[@]}"; do
    IFS='|' read -r code file desc cdesc <<< "$entry"
    if [ ! -f "$file" ]; then warn "Network file not found: $file. Skipping."; continue; fi
    if [ -n "$(network_method_id "$desc")" ]; then
      warn "Network '$desc' is already in the database. Skipping."; continue
    fi
    info "Network: $desc"
    run_py "$SCRIPT_DIR/add/add_network.py" "${COMMON_ARGS[@]}" \
      --species_code "$code" --network "$file" --description "$desc" --first_run "$first"
    first=false
    id=$(network_method_id "$desc")
    [ -n "$id" ] || fail "Network '$desc' was not created."
    report_rows "Genes in network '$desc'" "SELECT COUNT(*) FROM expression_networks WHERE method_id = $id"
  done
}

step_families() {
  if [ ! -f "$ORTHOGROUPS" ]; then warn "Orthogroups file not found ($ORTHOGROUPS). Skipping."; return 0; fi
  run_py "$SCRIPT_DIR/add/add_gene_families.py" "${COMMON_ARGS[@]}" \
    --orthogroups "$ORTHOGROUPS" --description "$GENE_FAMILIES_DESCRIPTION"
  report_rows "Gene families" "SELECT COUNT(*) FROM gene_families"
  report_rows "Gene families with at least one loaded gene" "SELECT COUNT(DISTINCT gene_family_id) FROM sequence_family"
}

step_tedistills() {
  if [ ! -f "$TEDISTILL_FASTA" ]; then warn "TEdistill file not found ($TEDISTILL_FASTA). Skipping."; return 0; fi
  run_py "$SCRIPT_DIR/add/add_tedistills.py" "${COMMON_ARGS[@]}" \
    --sequences "$TEDISTILL_FASTA" --species_dir "$SPECIES_DIR" --description "$TEDISTILL_DESCRIPTION"
  report_rows "TEdistills" "SELECT COUNT(*) FROM tedistills"
}

step_clusters() {
  local entry code file desc cdesc id
  if [ ${#NETWORKS[@]} -eq 0 ]; then warn "NETWORKS is empty. Skipping."; return 0; fi
  for entry in "${NETWORKS[@]}"; do
    IFS='|' read -r code file desc cdesc <<< "$entry"
    id=$(network_method_id "$desc")
    if [ -z "$id" ]; then warn "Network '$desc' is not in the database. Skipping its clusters."; continue; fi
    if [ "$(db_query "SELECT COUNT(*) FROM coexpression_clustering_methods WHERE network_method_id=$id")" -gt 0 ]; then
      warn "Network '$desc' already has clusters. Skipping."; continue
    fi
    info "Clusters: ${cdesc:-$desc} (network_method_id=$id)"
    run_py "$SCRIPT_DIR/build/calculate_clusters.py" "${COMMON_ARGS[@]}" \
      --network_method_id "$id" --description "${cdesc:-$desc clusters}"
  done
  report_rows "Co-expression clusters" "SELECT COUNT(*) FROM coexpression_clusters"
}

step_counts() {
  run_py "$SCRIPT_DIR/build/update_counts.py" "${COMMON_ARGS[@]}"
}

# ----------------------------------------------------------------------------- arguments

while [ $# -gt 0 ]; do
  case "$1" in
    --config) CONFIG_FILE="$2"; shift 2 ;;
    --from)   FROM_STEP="$2";   shift 2 ;;
    --only)   ONLY_STEP="$2";   shift 2 ;;
    --add-species) ADD_SPECIES=true; shift ;;
    --force)  FORCE=true;       shift ;;
    --verbose) VERBOSE=true;    shift ;;
    --list)   printf '%s\n' "${STEPS[@]}"; exit 0 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

is_step() { local s; for s in "${STEPS[@]}"; do [ "$s" = "$1" ] && return 0; done; return 1; }
for s in "$FROM_STEP" "$ONLY_STEP"; do
  [ -z "$s" ] || is_step "$s" || { echo "Unknown step: $s (see --list)" >&2; exit 1; }
done
in_list() { local x="$1" y; shift; for y in "$@"; do [ "$x" = "$y" ] && return 0; done; return 1; }
if $ADD_SPECIES; then
  [ -z "$ONLY_STEP" ] || { echo "--add-species cannot be combined with --only." >&2; exit 1; }
  if [ -n "$FROM_STEP" ] && ! in_list "$FROM_STEP" "${ADD_SPECIES_STEPS[@]}"; then
    echo "Step '$FROM_STEP' is not run by --add-species. Its steps are:" >&2
    echo "  ${ADD_SPECIES_STEPS[*]}" >&2
    exit 1
  fi
fi

# ----------------------------------------------------------------------------- configuration checks

if [ ! -f "$CONFIG_FILE" ]; then
  echo "Configuration file not found: $CONFIG_FILE" >&2
  echo "Create it with:  cp $SCRIPT_DIR/setup_variables.template.sh $SCRIPT_DIR/setup_variables.sh" >&2
  exit 1
fi
NETWORKS=()
# shellcheck source=/dev/null
source "$CONFIG_FILE"

missing=""
for v in DB_ADMIN DB_NAME DB_PASSWORD BASE_DIR DATA_DIR SPECIES_DIR LOG_DIR SPECIES_TABLE; do
  [ -n "${!v}" ] || missing+=" $v"
done
[ ${#SPECIES_ARRAY[@]} -gt 0 ] || missing+=" SPECIES_ARRAY"
[ -z "$missing" ] || { echo "Missing variables in $CONFIG_FILE:$missing" >&2; exit 1; }
[ "$DB_PASSWORD" != "change_me" ] || { echo "Set DB_PASSWORD in $CONFIG_FILE" >&2; exit 1; }
[ -d "$BASE_DIR/CoNekT" ] || { echo "BASE_DIR does not look like the repository root: $BASE_DIR" >&2; exit 1; }

# Steps to run, according to --from / --only
RUN_STEPS=()
started=false
for s in "${STEPS[@]}"; do
  if $ADD_SPECIES && ! in_list "$s" "${ADD_SPECIES_STEPS[@]}"; then continue; fi
  if [ -n "$ONLY_STEP" ]; then
    [ "$s" = "$ONLY_STEP" ] && RUN_STEPS+=("$s")
    continue
  fi
  if [ -z "$FROM_STEP" ] || [ "$s" = "$FROM_STEP" ]; then started=true; fi
  if $started; then RUN_STEPS+=("$s"); fi
done

# Required input files, checked before anything runs
declare -A REQUIRED=(
  [functional]="INTERPRO_XML GO_OBO CAZY_FAMILIES"
  [ontologies]="PO_OBO PECO_OBO"
  [species]="SPECIES_TABLE"
)
missing=""
for s in "${RUN_STEPS[@]}"; do
  for v in ${REQUIRED[$s]}; do
    [ -f "${!v}" ] || missing+=$'\n'"  $v=${!v}"
  done
done
[ -z "$missing" ] || { echo "Required input files not found:$missing" >&2; exit 1; }

# Every network listed in NETWORKS must exist: an entry left from the template, or with
# a wrong path, would otherwise be skipped and the species would end up without a network
if in_list networks "${RUN_STEPS[@]}"; then
  for entry in "${NETWORKS[@]}"; do
    IFS='|' read -r code file desc cdesc <<< "$entry"
    if [ -z "$code" ] || [ -z "$file" ] || [ -z "$desc" ]; then
      missing+=$'\n'"  malformed entry (expected 'code|file|network description|clusters description'): $entry"
    elif [ ! -f "$file" ]; then
      missing+=$'\n'"  $code: $file"
    fi
  done
  if [ -n "$missing" ]; then
    echo "Problems in NETWORKS ($CONFIG_FILE):$missing" >&2
    echo "List only the networks of the species being loaded (the template has example entries)." >&2
    exit 1
  fi
fi

# Virtual environment: the same one used by the web application
if [ "$VIRTUAL_ENV" != "$BASE_DIR/CoNekT" ]; then
  [ -f "$BASE_DIR/CoNekT/bin/activate" ] || { echo "Virtual environment not found in $BASE_DIR/CoNekT" >&2; exit 1; }
  # shellcheck source=/dev/null
  source "$BASE_DIR/CoNekT/bin/activate"
fi

mkdir -p "$LOG_DIR"
WORK_DIR=$(mktemp -d)
MYSQL_CNF="$WORK_DIR/client.cnf"
( umask 077
  printf '[client]\nuser=%s\npassword="%s"\nhost=localhost\ndatabase=%s\n' \
    "$DB_ADMIN" "${DB_PASSWORD//\"/\\\"}" "$DB_NAME" > "$MYSQL_CNF" )

CURRENT_STEP=""
on_exit() {
  local code=$?
  [ -n "$CHILD_PID" ] && kill "$CHILD_PID" 2>/dev/null
  rm -rf "$WORK_DIR"
  if [ $code -ne 0 ] && [ -n "$CURRENT_STEP" ]; then
    echo >&2
    echo "❌ Pipeline FAILED at step '$CURRENT_STEP' (exit code $code)." >&2
    echo "   Logs: $LOG_DIR" >&2
    local resume="$0"
    [ "$CONFIG_FILE" = "$SCRIPT_DIR/setup_variables.sh" ] || resume+=" --config $CONFIG_FILE"
    $ADD_SPECIES && resume+=" --add-species"
    if [ -n "$ONLY_STEP" ]; then resume+=" --only $CURRENT_STEP"; else resume+=" --from $CURRENT_STEP"; fi
    echo "   After fixing the problem, resume with:  $resume" >&2
  fi
}
trap on_exit EXIT
trap 'echo; echo "Interrupted by user." >&2; exit 130' INT TERM

[ -n "$MYSQL_CLIENT" ] || { echo "MariaDB client not found ('mariadb' or 'mysql'). Install it or add its folder to PATH." >&2; exit 1; }
db_query "SELECT 1" > /dev/null || { echo "Cannot connect to database '$DB_NAME' as '$DB_ADMIN'." >&2; exit 1; }

# --add-species from the start: the species must not be in the database yet, because
# running the annotation steps again would duplicate them (resume with --from instead)
if $ADD_SPECIES && [ -z "$FROM_STEP" ]; then
  existing=$(db_query "SELECT code FROM species WHERE code IN ($(species_sql_list)) ORDER BY code" | tr '\n' ' ')
  if [ -n "${existing// /}" ]; then
    echo "Already in database '$DB_NAME': $existing" >&2
    echo "Adding a species again would duplicate its annotations. Remove it from SPECIES_ARRAY," >&2
    echo "or, to resume an interrupted run, use --add-species --from <step>." >&2
    exit 1
  fi
fi

# Steps that erase data are refused on a database that already has species
species_in_db=$(db_query "SELECT COUNT(*) FROM species" 2>/dev/null) || species_in_db=0
if [ "${species_in_db:-0}" -gt 0 ] && ! $FORCE; then
  blocked=()
  for s in "${RUN_STEPS[@]}"; do
    if in_list "$s" "${DESTRUCTIVE_STEPS[@]}"; then blocked+=("$s"); fi
  done
  if [ ${#blocked[@]} -gt 0 ]; then
    echo "Database '$DB_NAME' already has $species_in_db species. These steps would erase data:" >&2
    echo "  ${blocked[*]}" >&2
    echo "To add species, use --add-species. To reload everything, drop and re-create" >&2
    echo "the database first, or use --force if you really want to run them." >&2
    exit 1
  fi
fi

# Arguments accepted by every populate script
COMMON_ARGS=(--db_admin "$DB_ADMIN" --db_name "$DB_NAME" --db_password "$DB_PASSWORD"
             --logdir "$LOG_DIR" --db_verbose "${DB_VERBOSE:-false}" --py_verbose "${PY_VERBOSE:-true}")

# ----------------------------------------------------------------------------- run

echo "CoNekT Grasses population pipeline"
echo "  Config : $CONFIG_FILE"
echo "  Species: ${SPECIES_ARRAY[*]}"
echo "  Steps  : ${RUN_STEPS[*]}"
$ADD_SPECIES && echo "  Mode   : --add-species (existing species are not changed)"
echo "  Logs   : $LOG_DIR"

pipeline_start=$(date +%s)
SUMMARY=()
STEP_NUM=0
for s in "${RUN_STEPS[@]}"; do
  CURRENT_STEP="$s"
  STEP_NUM=$(( STEP_NUM + 1 ))
  log_step "$s"
  t0=$(date +%s)
  "step_$s"
  SUMMARY+=("$(printf '%-14s %s' "$s" "$(fmt_time $(( $(date +%s) - t0 )))")")
done
CURRENT_STEP=""

echo
echo "=============================================================================="
echo "✅ Pipeline completed successfully in $(fmt_time $(( $(date +%s) - pipeline_start )))"
printf '   %s\n' "${SUMMARY[@]}"
echo "   Logs: $LOG_DIR"
echo "=============================================================================="

# CoNekT Grasses

> A web platform for the exploration and analysis of gene expression and co-expression networks in grass species.

CoNekT Grasses derives from CoNekT (Co-expression Network Toolkit), described in Proost *et al.* 2018 ([https://doi.org/10.1093/nar/gky336](https://doi.org/10.1093/nar/gky336)), an interactive and open-source web server dedicated to the analysis of gene expression data. CoNekT Grasses adapts it to grass species and extends it with features such as transposable elements, transcription regulators and expression specificity by sample groups.

---

## Table of Contents

- [System Requirements](#system-requirements)
- [Installation Overview](#installation-overview)
- [1. System Packages](#1-system-packages)
- [2. Clone the Repository and Create the Virtual Environment](#2-clone-the-repository-and-create-the-virtual-environment)
- [3. Database (MariaDB)](#3-database-mariadb)
- [4. Flask Configuration and Database Initialization](#4-flask-configuration-and-database-initialization)
- [5. Running the Tests](#5-running-the-tests)
- [6. Starting the Web Application](#6-starting-the-web-application)
- [Data Preparation](#data-preparation)
- [Populating the Database](#populating-the-database)
- [Adding New Data](#adding-new-data)
- [Production Deployment (Apache + mod_wsgi)](#production-deployment-apache--mod_wsgi)
- [Documentation](#documentation)
- [Troubleshooting](#troubleshooting)
- [Contributing](#contributing)
- [Team](#team)
- [Licenses](#licenses)

---

## System Requirements

| Requirement | Minimum | Recommended |
|-------------|---------|-------------|
| OS | Linux | Ubuntu 22.04 LTS (tested) |
| Python | 3.8 (required) | — |
| Database | MariaDB 10.6 | — |
| RAM | 16 GB | 32–64 GB for large data sets |
| Disk | 20 GB | Tens of GB for many species |
| Permissions | `sudo` access | — |

> **Tested configuration:** Ubuntu 22.04.5 LTS, Python 3.8.20 (deadsnakes PPA), MariaDB 10.6.23 (Ubuntu package).

---

## Installation Overview

1. Install system packages (Python 3.8, MariaDB, build dependencies).
2. Clone the repository and create the Python virtual environment.
3. Create the MariaDB user and databases.
4. Create `CoNekT/config.py` and initialize the database tables.
5. Run the automated tests.
6. Start the web application.
7. Prepare your data and run the population pipeline.

Every command below is run from the **repository root** (the `conekt_grasses/` folder) unless stated otherwise.

> ⚠️ **Conda users:** if your prompt shows `(base)` or another Conda environment, run `conda deactivate` first. Conda's Python and libraries interfere with the virtual environment used by CoNekT Grasses.

---

## 1. System Packages

Check what is already installed:

```bash
git --version
python3.8 --version
mariadb --version
```

Install Python 3.8. It is not available in the default repositories of recent Ubuntu releases, so the [deadsnakes PPA](https://launchpad.net/~deadsnakes/+archive/ubuntu/ppa) is used (check that the PPA supports your Ubuntu release):

```bash
sudo apt update
sudo apt install software-properties-common
sudo add-apt-repository ppa:deadsnakes/ppa
sudo apt update
sudo apt install python3.8 python3.8-venv python3.8-dev
```

Install MariaDB, Git and the build dependencies (`mysqlclient` and `mod_wsgi` are compiled during the Python installation):

```bash
sudo apt install git mariadb-server build-essential pkg-config libmysqlclient-dev \
                 apache2 apache2-dev libapache2-mod-wsgi-py3
sudo mysql_secure_installation
```

> `apache2` and `libapache2-mod-wsgi-py3` are only used in production, but `apache2-dev` is needed to build the `mod-wsgi` Python package listed in `requirements.txt`.

---

## 2. Clone the Repository and Create the Virtual Environment

```bash
git clone https://github.com/labbces/conekt_grasses.git
cd conekt_grasses
```

The virtual environment is created **inside the `CoNekT/` folder** (the helper scripts `run` and `run_tests.sh` expect it there):

```bash
python3.8 -m venv CoNekT
source CoNekT/bin/activate
python -m pip install --upgrade pip wheel
pip install -r requirements.txt
```

Check that the environment is active and uses Python 3.8:

```bash
which python      # .../conekt_grasses/CoNekT/bin/python
python --version  # Python 3.8.x
```

The same virtual environment is used by the web application **and** by the population scripts; no second environment is needed.

> In a new terminal, activate it again with `source CoNekT/bin/activate` (after `conda deactivate`, if you use Conda).

---

## 3. Database (MariaDB)

### 3.1 User and databases

Open MariaDB as root:

```bash
sudo mariadb
```

Create the user, the main database and the **test** database (used by the automated tests):

```sql
CREATE USER 'conekt_grasses_admin'@'localhost' IDENTIFIED BY 'YOUR_DB_PASSWORD';

CREATE DATABASE conekt_grasses_db      CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE conekt_grasses_db_test CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

GRANT INDEX, CREATE, DROP, SELECT, UPDATE, DELETE, ALTER, EXECUTE, INSERT
  ON conekt_grasses_db.*      TO 'conekt_grasses_admin'@'localhost';
GRANT INDEX, CREATE, DROP, SELECT, UPDATE, DELETE, ALTER, EXECUTE, INSERT
  ON conekt_grasses_db_test.* TO 'conekt_grasses_admin'@'localhost';
GRANT FILE ON *.* TO 'conekt_grasses_admin'@'localhost';

FLUSH PRIVILEGES;
EXIT;
```

> ⚠️ **Test database password:** the automated tests connect with a fixed URI defined in `CoNekT/tests/config.py`:
> `mysql+pymysql://conekt_grasses_admin:admin@localhost/conekt_grasses_db_test`.
> On a **development/test machine**, either use `admin` as the password, or edit `CoNekT/tests/config.py` locally (do not commit it). Never use `admin` on a production server.

> **Character set:** the installation, the tests and the full population pipeline were tested with `utf8mb4` / `utf8mb4_unicode_ci`. (Earlier versions of this guide recommended `latin1` because of `sqlalchemy-migrate`; CoNekT Grasses v0.4 uses Alembic/Flask-Migrate.)

Check the connection with the new user:

```bash
mariadb -u conekt_grasses_admin -p -e "SHOW DATABASES LIKE 'conekt%';"
```

### 3.2 Increase `max_allowed_packet`

Large inserts (expression profiles, networks) need a bigger packet size:

```bash
sudo nano /etc/mysql/mariadb.conf.d/50-server.cnf
```

Add or edit, in the `[mysqld]` section:

```ini
max_allowed_packet = 512M
```

Restart MariaDB and verify (expected: `536870912`):

```bash
sudo systemctl restart mariadb
mariadb -u conekt_grasses_admin -p -e "SHOW VARIABLES LIKE 'max_allowed_packet';"
```

<details>
<summary><b>Alternative: MariaDB from a binary tarball</b> (e.g. a newer version on a data disk)</summary>

Download a binary tarball from [mariadb.org/download](https://mariadb.org/download/). The example uses MariaDB 12.2.2 installed under `/data`:

```bash
sudo mkdir -p /data/
cd ~/Downloads/
tar xzf mariadb-12.2.2-linux-systemd-x86_64.tar.gz
sudo mv mariadb-12.2.2-linux-systemd-x86_64/ /data/
sudo groupadd mysql
sudo useradd -g mysql mysql
sudo ln -s /data/mariadb-12.2.2-linux-systemd-x86_64/ /usr/local/mysql
cd /usr/local/mysql
sudo mkdir -p tmp
sudo chown -R mysql:mysql .
sudo ./scripts/mariadb-install-db --user=mysql
sudo chown -R root .
sudo chown -R mysql data
sudo chown -R mysql:mysql tmp
```

Create `/etc/mysql/my.cnf` using the [`my.cnf`](my.cnf) template from this repository (adjust `innodb_buffer_pool_size` to 70–80% of the RAM available to the database), then start the server:

```bash
sudo ./bin/mariadbd-safe --defaults-file=/etc/mysql/my.cnf --user=mysql &
```

Then continue with [3.1 User and databases](#31-user-and-databases), using `./bin/mariadb` instead of `sudo mariadb`.

</details>

---

## 4. Flask Configuration and Database Initialization

Create the configuration file from the template:

```bash
cd CoNekT
cp config.template.py config.py
nano config.py
```

Set at least:

```python
SQLALCHEMY_DATABASE_URI = 'mysql+pymysql://conekt_grasses_admin:YOUR_DB_PASSWORD@localhost/conekt_grasses_db'
```

> On a **production** server also set `DEBUG = False` and `TESTING = False`, and change `SECRET_KEY` to a fixed random value (e.g. the output of `python -c "import secrets; print(secrets.token_hex(32))"`).

Create the tables. This must be run **from the `CoNekT/` folder** (where `run.py` is):

```bash
export FLASK_APP=run.py
flask initdb
cd ..
```

Check the result (v0.4 creates 56 tables):

```bash
mariadb -u conekt_grasses_admin -p -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='conekt_grasses_db';"
```

> The `CoNekT/migrations/` folder is part of the repository: **do not delete it**. See the [Alembic Migration Guide](CoNekT/docs/source/migrations.md) for schema changes.

---

## 5. Running the Tests

From the repository root:

```bash
./run_tests.sh             # all tests
./run_tests.sh --cov       # with coverage report
./run_tests.sh --html      # with an HTML report
./run_tests.sh --help      # all options
```

A successful run ends with `✅ Todos os testes passaram com sucesso!` and exit code 0. Logs and reports are saved in `CoNekT/tests/results/`.

> Some tests are skipped by design (e.g. BLAST is disabled, or they need data not present in the synthetic test set). Reference result for v0.4: **127 passed, 14 skipped**.

More details: [Running tests](CoNekT/docs/source/run_tests.md).

---

## 6. Starting the Web Application

```bash
./run
```

The terminal shows `Running on http://127.0.0.1:5000/`. Open that address in a browser. Press `Ctrl+C` to stop.

The web application is **not required** to populate the database; it is useful afterwards to check how the data was loaded. Right after installation the site is empty.

**Accessing a remote server:** `flask run` only listens on the server itself. From your own computer, open an SSH tunnel and browse `http://localhost:5000`:

```bash
ssh -N -L 5000:127.0.0.1:5000 user@server
```

---

## Data Preparation

Organize the input data in a directory **outside** the repository. Its location and sub-folder names are configured in `setup_variables.sh` (see [Populating the Database](#populating-the-database)), so both the layout below and the older layout (`FunctionalData/`, `ComparativeGenomics/`) are supported.

### Directory structure

```
data/                                        # DATA_DIR
├── Functional Data/                         # FUNCTIONAL_DIR
│   ├── interpro.xml                         # InterPro entries (XML, uncompressed)
│   ├── go.obo                               # Gene Ontology
│   ├── CAZyDB.08062022.fam-activities.txt   # CAZy families
│   └── TRs/RulesFull_*.txt                  # Transcription regulator rules         (optional)
├── Ontology/                                # ONTOLOGY_DIR
│   ├── po.obo                               # Plant Ontology (OBO format)
│   └── peco.obo                             # Plant Experimental Conditions Ontology (OBO format)
├── Comparative Genomics/                    # COMPARATIVE_DIR
│   └── Orthogroups.txt                      # Gene families (OrthoFinder)            (optional)
├── Transposable Elements/                   # TE_DIR                                 (optional)
│   ├── TE_Classes.tsv
│   └── distilledTE.flTE.iter56.fa
└── Species/                                 # SPECIES_DIR
    ├── info_species.tsv                     # Species table
    └── <CODE>/                              # One folder per species, e.g. Osa/
        ├── <CODE>_cds.fa                    # CDS sequences                          (required)
        ├── <CODE>_rnas.fa                   # RNA sequences                          (required)
        ├── <CODE>_cds_description.txt       # Gene descriptions
        ├── <CODE>_interproscan.tsv          # InterProScan results (see below)
        ├── <CODE>_go.txt                    # GO annotation
        ├── <CODE>_cazymes.txt               # CAZyme annotation
        ├── <CODE>_expression_matrix.txt     # Expression matrix (TPM)
        ├── <CODE>_expression_annotation.txt # Sample annotation
        ├── <CODE>_list_TFs_OTRs_Orphans_Domains.txt   # TR associations      (optional)
        ├── <CODE>_te_copies.fa              # TE copies                              (optional)
        ├── <CODE>_te_expression_matrix.txt      # TE expression                      (optional)
        └── <CODE>_te_expression_annotation.txt  # TE sample annotation               (optional)
```

> ⚠️ **File names** must follow the `<CODE>_<filetype>` convention exactly, with the same species code used in the folder name, in `info_species.tsv` and in `SPECIES_ARRAY`. Per-species files that are missing are skipped with a warning.

**InterProScan** results are accepted under any of these names, compressed or not: `<CODE>_interproscan.tsv[.gz]`, `<CODE>.aa.nonStop.interpro.tsv[.gz]`. Compressed files are decompressed to a temporary folder; the originals are not modified.

**Ontologies** must be in OBO format. Download the current releases with:

```bash
wget -O po.obo   http://purl.obolibrary.org/obo/po.obo
wget -O peco.obo http://purl.obolibrary.org/obo/peco.obo
```

### info_species.tsv

Tab-separated, one species per line. Lines starting with `#` are comments. Only the species listed in `SPECIES_ARRAY` are loaded.

```tsv
#Species_name	Code	Source	Genome_Transcriptome_version	DOI
Oryza sativa	Osa	Phytozome	Osativa_v7_0	10.1093/nar/gkl976
Setaria italica	Sit	Phytozome	Sitalica_v2_2	10.1038/nbt.2196
Sugarcane pan-transcriptome v1	Scp1	LabBCES	Scp_v1	-
```

| Column | Description |
|--------|-------------|
| `Species_name` | Full species name or assembly description |
| `Code` | Short species code used everywhere (e.g. `Osa`) |
| `Source` | Origin of the genome/transcriptome (e.g. Phytozome, LabBCES) |
| `Genome_Transcriptome_version` | Assembly version |
| `DOI` | Publication DOI. Use `-` or leave it empty if there is none. The reference is fetched from CrossRef (internet access required) |

> The older 7-column format (with `CDS_file` and `RNA_file` paths) is also accepted; the extra columns are ignored because the FASTA paths are built from the species code.

### Expression annotation file

`<CODE>_expression_annotation.txt` describes each sample (column) of the expression matrix. Tab-separated, with a header line, **9 or 10 columns**:

```
SampleID	DOI	ConditionDescription	Replicate	Strandness	Layout	PO_anatomy	PO_dev_stage	PECO	[SampleGroups]
```

```tsv
SampleID	DOI	ConditionDescription	Replicate	Strandness	Layout	PO_anatomy	PO_dev_stage	PECO
SRR768594	10.1038/nbt.3019	Segment 01	1	unstranded	single-end	PO:0025034
SRR17151210	10.1111/jipb.13357	cold stress - 2h	3	strand specific	paired-end	PO:0025034
```

| Column | Description | Required |
|--------|-------------|----------|
| `SampleID` | SRA run accession or other unique identifier; must match a column of the expression matrix | ✅ |
| `DOI` | Publication DOI of the data set | ✅ |
| `ConditionDescription` | Free-text description of the condition | ✅ |
| `Replicate` | Replicate number — **integers only** (1, 2, 3…) | ✅ |
| `Strandness` | `unstranded` or `strand specific` | ✅ |
| `Layout` | `single-end` or `paired-end` | ✅ |
| `PO_anatomy` | Plant Ontology term of the tissue (e.g. `PO:0025034`) | ✅ |
| `PO_dev_stage` | Plant Ontology term of the developmental stage | optional |
| `PECO` | PECO term of the experimental condition | optional |
| `SampleGroups` | 10th column, sample groups used for specificity, e.g. `tissue:root;treatment:control` | optional |

> ⚠️ The loader **stops with an error** if: a line does not have 9 or 10 columns (an empty line at the end of the file counts!), `Replicate` is not an integer, `PO_anatomy` is empty, or a PO/PECO term does not exist in the loaded ontologies (e.g. obsolete or mistyped terms). Check the file before a long run — see [Troubleshooting](#troubleshooting).

---

## Populating the Database

The script `CoNekT/scripts/populate_conekt_grasses.sh` runs all population steps in the right order, checks the database after each step and stops at the first error.

### 1. Configure

```bash
cd CoNekT/scripts
cp setup_variables.template.sh setup_variables.sh
nano setup_variables.sh
```

Set at least `DB_PASSWORD`, `BASE_DIR`, `DATA_DIR`, the sub-folder names, `SPECIES_ARRAY` and `NETWORKS`. Each variable is documented in the file.

> `setup_variables.sh` contains your password and local paths and is ignored by Git. Never commit it.

Co-expression networks are listed one per line in `NETWORKS` (`species code|network file|network description|clusters description`):

```bash
NETWORKS=(
  "Osa|$SPECIES_DIR/Osa/Osa_PRJNA190188_network.txt|Rice network (PRJNA190188, leaf sections)|Rice coexpression clusters (PRJNA190188, leaf sections)"
)
```

Clusters are computed for every network in the list; the network id is looked up in the database automatically.

### 2. Run

Long runs should be started inside `tmux` (or `screen`), so they survive a lost SSH connection:

```bash
tmux new -s populate
./populate_conekt_grasses.sh
# detach: Ctrl+B then D        re-attach later: tmux attach -t populate
```

The screen shows each step, its progress and the number of records loaded:

```
==============================================================================
[2026-12-10 09:29:03] STEP 2/19: functional
==============================================================================
  -> running add_functional_data.py ...
     ⏳ 00:00:25 | 20000/47658 entries processed and committed...
```

The full output of each step is written to `$LOG_DIR/pipeline_<step>.log` (default: `CoNekT/scripts/add/logs_populate/`). A successful run ends with `✅ Pipeline completed successfully` and the time spent in each step.

| Option | Description |
|--------|-------------|
| `--list` | List the steps in order |
| `--from STEP` | Start at a given step (e.g. after fixing an error) |
| `--only STEP` | Run a single step |
| `--verbose` | Also show the full output of the Python scripts on screen |
| `--config FILE` | Use another configuration file |

Steps: `initdb functional ontologies tr_families te_classes species descriptions interproscan go cazymes trs expression te_expression specificity networks families tedistills clusters counts`. Optional steps whose input files do not exist are skipped with a warning.

If a step fails, the script shows the last lines of its log and the command to resume, e.g.:

```
❌ Pipeline FAILED at step 'expression' (exit code 1).
   After fixing the problem, resume with:  ./populate_conekt_grasses.sh --from expression
```

> To restart from scratch, drop and re-create the database (section [3.1](#31-user-and-databases)) before running the pipeline again.

### Runtime

Measured on a desktop (Ubuntu 22.04) with one species, *Setaria italica* (34,584 genes, 21 samples, one network):

| Step | Time |
|------|------|
| functional data, ontologies, species, annotations, expression, specificity, network | ~6 min |
| gene families (`Orthogroups.txt` with all species) | ~21 min |
| co-expression clusters (HCCA, one network) | ~15 min |
| **Total** | **~42 min** |

Large species take much longer: the sugarcane pan-transcriptome (`Scp1`) takes **24–72 hours**.

---

## Adding New Data

The scripts in `CoNekT/scripts/add/` (data loading) and `CoNekT/scripts/build/` (computed data) can also be run individually, with the same virtual environment. Every script describes its options with `--help`:

```bash
source CoNekT/bin/activate
CoNekT/scripts/add/add_expression_data.py --help
```

To add a new species to an existing database, run the per-species steps for that species only, with a copy of `setup_variables.sh` where `SPECIES_ARRAY=( NEW )`:

```bash
./populate_conekt_grasses.sh --config setup_new_species.sh --only species
./populate_conekt_grasses.sh --config setup_new_species.sh --only descriptions
# ... interproscan, go, cazymes, expression, specificity, networks, clusters
./populate_conekt_grasses.sh --config setup_new_species.sh --only counts
```

Step-by-step examples of each script: [Data population guide](CoNekT/docs/source/populate_conekt.md).

---

## Production Deployment (Apache + mod_wsgi)

See [Setting up mod_wsgi with Apache](CoNekT/docs/source/apache_wsgi.md). Remember to set `DEBUG = False` and a fixed `SECRET_KEY` in `config.py`.

---

## Documentation

Build the HTML documentation with Sphinx (it uses the MyST Markdown parser, `extensions = ["myst_parser"]` in `conf.py`):

```bash
source CoNekT/bin/activate
cd CoNekT/docs/
sphinx-build -b html source/ build/
xdg-open build/index.html
```

Other guides:

- [Database setup](CoNekT/docs/source/conekt_grasses_mariadb.md)
- [Data population guide](CoNekT/docs/source/populate_conekt.md)
- [Alembic Migration Guide](CoNekT/docs/source/migrations.md)
- [Running tests](CoNekT/docs/source/run_tests.md)
- [Building the database step by step](CoNekT/docs/source/building/)

---

## Troubleshooting

| Problem | Likely cause | Solution |
|---------|-------------|----------|
| Packages compile against the wrong Python, or `pip` installs outside the project | A Conda environment is active (`(base)` in the prompt) | `conda deactivate`, then `source CoNekT/bin/activate` |
| `flask initdb`: *Could not locate a Flask application* | Command run outside `CoNekT/` | `cd CoNekT` before `flask initdb` |
| Tests fail with `Access denied for user 'conekt_grasses_admin'` | Test DB password is not `admin`, or `conekt_grasses_db_test` does not exist | See [3.1](#31-user-and-databases) |
| `populate_conekt_grasses.sh: Permission denied` | Execute bit lost when copying the file | `chmod +x CoNekT/scripts/populate_conekt_grasses.sh` |
| `Configuration file not found ... setup_variables.sh` | Configuration not created | `cp setup_variables.template.sh setup_variables.sh` |
| `max_allowed_packet` error | Packet size too small | Set `max_allowed_packet = 512M` ([3.2](#32-increase-max_allowed_packet)) |
| `Error parsing annotation line` | Annotation line without 9/10 columns (often an empty last line) | `awk -F'\t' '{print NF}' FILE \| sort \| uniq -c` must show only 9 or 10 |
| Expression step fails on an ontology term | PO/PECO term in the annotation file not present in `po.obo`/`peco.obo` | Fix the term, or update the ontology files and re-run `--only ontologies` |
| `Species 'X' is in SPECIES_ARRAY but not in info_species.tsv` | Code mismatch, or the line is commented with `#` | Use the same code in the folder, the table and `SPECIES_ARRAY` |
| Specificity results differ between installations | `scipy` missing (older `requirements.txt`): the fuzzy method silently falls back to a fixed threshold | `pip install -r requirements.txt` (includes `scipy`) |
| Flask app does not start | `CoNekT/config.py` missing or wrong DB URI | See [section 4](#4-flask-configuration-and-database-initialization) |

---

## Contributing

1. Create a branch from the development branch: `git checkout -b feature/my-feature`
2. Commit your changes with clear messages
3. Run `./run_tests.sh` before pushing
4. Open a Pull Request describing what changed and how it was tested

Never commit credentials or local paths (`config.py`, `setup_variables.sh`, local changes to `tests/config.py`).

---

## Team

### Developers

* Dr. Renato Augusto Correa dos Santos (dev leader)
* Prof. Dr. Diego M. Riaño-Pachón (group leader)
* Gustavo Lelli
* João Leite Novoletti
* Andreza Mattoso da Cunha
* Paulo Turquetti

### Previous collaborators

* David Texeira Ferraz
* Bianca Santos Pastos
* Arthur Shuzo Owtake Cardoso
* Luis Bezerra
* Felipe Vaz Peres
* Jorge Muñoz

---

## Licenses

* [LabBCES LICENSE](LICENSE)
* [Original CoNekT license (Dr. Sebastian Proost)](LICENSE_CoNekT.md)

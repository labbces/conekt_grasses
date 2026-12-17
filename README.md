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

Install Python 3.8. Ubuntu 22.04 ships Python 3.10, and 3.8 is not available in its default repositories, so the [deadsnakes PPA](https://launchpad.net/~deadsnakes/+archive/ubuntu/ppa) is used (check that the PPA supports your Ubuntu release). The `software-properties-common` package provides the `add-apt-repository` command used to add the PPA; it is often already installed, in which case `apt` just says so.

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

`mysql_secure_installation` asks a few questions. Recommended answers:

| Question | Answer | Why |
|---|---|---|
| Enter current password for root | Enter (empty) | root has no password yet |
| Switch to unix_socket authentication | `n` | On Ubuntu, root already logs in through the socket (`sudo mariadb`) |
| Change the root password | `n` | root stays protected by the socket; CoNekT uses its own user |
| Remove anonymous users | `Y` | Removes accounts without a name |
| Disallow root login remotely | `Y` | root can only log in from this machine |
| Remove test database and access to it | `Y` | Removes a sample database open to every user |
| Reload privilege tables now | `Y` | Applies the changes immediately |

> If you already set a root password, that is fine: `sudo mariadb` keeps working without it. To check how root authenticates:
> `sudo mariadb -e "SHOW GRANTS FOR 'root'@'localhost';"`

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

> The activation only lasts for the current terminal session. Whenever you open a new terminal (or a new SSH session), activate it again from the repository root: `source CoNekT/bin/activate` (run `conda deactivate` first if you use Conda). The `./run` and `./run_tests.sh` scripts activate it by themselves.

---

## 3. Database (MariaDB)

### 3.1 User and databases

Open MariaDB as root:

```bash
sudo mariadb
```

Create the user, the main database and the **test** database (used by the automated tests). Replace `YOUR_DB_PASSWORD` with a password of your choice before running the block; you will use the same password in `CoNekT/config.py` (section 4).

```sql
-- Replace YOUR_DB_PASSWORD below with your own password
CREATE USER 'conekt_grasses_admin'@'localhost' IDENTIFIED BY 'YOUR_DB_PASSWORD';

CREATE DATABASE conekt_grasses_db      CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE conekt_grasses_db_test CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

GRANT INDEX, CREATE, DROP, SELECT, UPDATE, DELETE, ALTER, EXECUTE, INSERT
  ON conekt_grasses_db.*      TO 'conekt_grasses_admin'@'localhost';
GRANT INDEX, CREATE, DROP, SELECT, UPDATE, DELETE, ALTER, EXECUTE, INSERT
  ON conekt_grasses_db_test.* TO 'conekt_grasses_admin'@'localhost';
GRANT FILE ON *.* TO 'conekt_grasses_admin'@'localhost';
EXIT;
```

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

In the `[mysqld]` section, add the line below. The default file may contain a commented line such as `#max_allowed_packet = 1G`: lines starting with `#` have no effect, and the actual default (16M) is too small. 512M is the value tested with the full pipeline.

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

> Tested with **MariaDB 12.2.2** on Ubuntu 22.04 (installation, `flask initdb` and the automated tests). Using another version is up to you.
>
> This **replaces** the `apt` installation: do not use it on a machine that already has the `mariadb-server` package (the `mysql` user and port 3306 would conflict). In section 1, skip `mariadb-server` and `mysql_secure_installation`, but install the other packages (including `libmysqlclient-dev`).

Download the **systemd** binary tarball and its checksum list from the MariaDB archive, check it and move it to `/data`:

```bash
sudo apt install libaio1                      # Ubuntu 22.04 (on 24.04: libaio1t64)
V=12.2.2                                      # MariaDB version
cd /tmp
wget https://archive.mariadb.org/mariadb-$V/bintar-linux-systemd-x86_64/mariadb-$V-linux-systemd-x86_64.tar.gz \
     https://archive.mariadb.org/mariadb-$V/bintar-linux-systemd-x86_64/sha256sums.txt
sha256sum -c sha256sums.txt                   # must show: mariadb-...tar.gz: OK
tar xzf mariadb-$V-linux-systemd-x86_64.tar.gz
sudo mkdir -p /data
sudo mv mariadb-$V-linux-systemd-x86_64/ /data/
```

Create a system user without login, link the installation to `/usr/local/mysql` (the path the MariaDB binaries use by default) and create the system tables:

```bash
sudo groupadd mysql
sudo useradd -r -g mysql -s /bin/false mysql
sudo ln -s /data/mariadb-$V-linux-systemd-x86_64/ /usr/local/mysql
cd /usr/local/mysql
sudo mkdir -p tmp
sudo chown -R mysql:mysql .
sudo ./scripts/mariadb-install-db --user=mysql
sudo chown -R root .
sudo chown -R mysql data tmp
```

Copy the [`my.cnf`](my.cnf) template of this repository to **`/etc/my.cnf`** and adjust `innodb_buffer_pool_size` (marked `ADJUST`: 70–80% of the RAM only on a server dedicated to the database, much less on a machine with other work):

```bash
sudo cp <repository>/my.cnf /etc/my.cnf
sudo nano /etc/my.cnf
```

> Use `/etc/my.cnf`, not `/etc/mysql/my.cnf`: on Ubuntu, the latter belongs to the `mysql-common` package (installed with `libmysqlclient-dev`) and is a link to another file. Do not add `skip_name_resolve`: CoNekT connects through TCP (`127.0.0.1`), which would then no longer match the `conekt_grasses_admin@localhost` account (error 1130, *Host '127.0.0.1' is not allowed*).

Start MariaDB with the systemd service included in the tarball, so that it starts at boot, and secure it:

```bash
sudo cp support-files/systemd/mariadb.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now mariadb
sudo ./bin/mariadb-secure-installation        # same questions and answers as in section 1
```

Warnings about `max_open_files` and `table_cache` in the log are harmless (MariaDB lowers the values to the limit of the service).

Add the MariaDB programs to the `PATH` of every user. This is **required**: the population pipeline calls the `mariadb` client. The folder goes at the **end** of the `PATH`, so that `pip` keeps using the `mysql_config` of `libmysqlclient-dev` when it builds `mysqlclient`:

```bash
echo 'export PATH="$PATH:/usr/local/mysql/bin"' | sudo tee /etc/profile.d/mariadb-tarball.sh
```

Log out and in again, check with `which mariadb` (expected: `/usr/local/mysql/bin/mariadb`), then continue with [3.1 User and databases](#31-user-and-databases). The `max_allowed_packet = 512M` of section 3.2 is already in the template.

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

The tests connect with the same user and password as `CoNekT/config.py` (section 4), to the `conekt_grasses_db_test` database created in section 3.1. To use another connection, set `CONEKT_TEST_DATABASE_URI` before running them. The tests delete all tables of that database, so its name must end with `_test`.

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

### Accessing the site from another computer

`./run` only listens on the machine where it runs (`127.0.0.1`). To open the site from your own computer, use an SSH tunnel and browse `http://localhost:5000`:

- **CoNekT runs on the server you log in to:**

  ```bash
  ssh -N -L 5000:127.0.0.1:5000 user@server
  ```

- **CoNekT runs one step further** (a VM or container inside the server): start it with `./run --host 0.0.0.0`, so that it also listens on the VM's network address, and point the tunnel to that address:

  ```bash
  ssh -N -L 5000:<VM_IP>:5000 user@server
  ```

> ⚠️ `./run` starts Flask's **development server with the debugger enabled**, which lets anyone who reaches the page run code on the machine. Use `--host 0.0.0.0` only on a machine that is not reachable from outside (such as a VM behind NAT), and never on a server. For a server, see [Production Deployment](#production-deployment-apache--mod_wsgi).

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

> ⚠️ The template comes with example entries in `NETWORKS`. Replace them with the networks of the species in `SPECIES_ARRAY`. The pipeline checks the list before it starts and stops if a network file does not exist.

Clusters are computed for every network in the list that does not have clusters yet; the network id is looked up in the database automatically.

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
| `--add-species` | Add new species to a populated database (see [Adding New Data](#adding-new-data)) |
| `--force` | Allow the steps that erase data (`initdb`, `functional`, `ontologies`, `tr_families`) on a database that already has species |
| `--verbose` | Also show the full output of the Python scripts on screen |
| `--config FILE` | Use another configuration file |

Steps: `initdb functional ontologies tr_families te_classes species descriptions interproscan go cazymes trs expression te_expression specificity networks families tedistills clusters counts`. Optional steps whose input files do not exist are skipped with a warning.

If a step fails, the script shows the last lines of its log and the command to resume, e.g.:

```
❌ Pipeline FAILED at step 'expression' (exit code 1).
   After fixing the problem, resume with:  ./populate_conekt_grasses.sh --from expression
```

> To restart from scratch, drop and re-create the database (section [3.1](#31-user-and-databases)) before running the pipeline again. On a database that already has species, the pipeline refuses the steps that would erase data.

### Runtime

Measured on a desktop (Ubuntu 22.04) with one species, *Setaria italica* (34,584 genes, 21 samples, one network):

| Step | Time |
|------|------|
| functional data, ontologies, species, annotations, expression, specificity, network | ~6.5 min |
| gene families (`Orthogroups.txt` with all species) | ~10 s |
| co-expression clusters (HCCA, one network) | ~16 min |
| **Total** | **~22 min** |

Large species take much longer: the sugarcane pan-transcriptome (`Scp1`) takes **24–72 hours**.

---

## Adding New Data

There are two ways to add a species to CoNekT Grasses:

- **Load everything again**: put all species, old and new, in `SPECIES_ARRAY` and run the full pipeline on an empty database (drop and re-create it, section [3.1](#31-user-and-databases)). This is the normal way to build the database for the first time, and the only way when shared data changes (new InterPro, GO or ontology files, or a new OrthoFinder run, see below). It can take days with large species such as `Scp1`.
- **Add only the new species** with `--add-species`, described below. The species already in the database are not changed.

### Adding a species with `--add-species`

Before you start:

1. Put the species files in `$SPECIES_DIR/<CODE>/`, named `<CODE>_<filetype>` (see [Data Preparation](#data-preparation)).
2. Add a line for the species to `info_species.tsv` (column 2 = the species code; the line must not start with `#`).
3. **Gene families:** the species must be in the `Orthogroups.txt` file that was used to load the database, i.e. the original OrthoFinder run must have included it. If OrthoFinder was run again to include the new species, its orthogroup numbers no longer match the families in the database: set a new `GENE_FAMILIES_DESCRIPTION` (e.g. `"OrthoFinder 2027, 6 species"`) so that a new set of families is created for all species, instead of mixing the two runs.
4. Create a configuration file for the new species, in `CoNekT/scripts`:

   ```bash
   cd CoNekT/scripts
   cp setup_variables.sh setup_new_species.sh
   nano setup_new_species.sh
   ```

   Set `SPECIES_ARRAY` to the **new** species only (e.g. `SPECIES_ARRAY=( Sit )`) and leave in `NETWORKS` only the networks of the new species. Any `setup_*.sh` file is ignored by Git, as it contains the database password.

Then run, inside `tmux` for long runs:

```bash
./populate_conekt_grasses.sh --config setup_new_species.sh --add-species
```

`--add-species` runs only the steps that add data of the species in `SPECIES_ARRAY` and of the networks in `NETWORKS`, in this order: `species descriptions interproscan go cazymes trs expression te_expression specificity networks families clusters counts`. If a step fails, fix the problem and resume with the command the pipeline shows (`--add-species --from <step>`).

> Reference: adding *Brachypodium distachyon* (32,439 transcripts, one network) to a database with *Setaria italica* took about 27 minutes, 21 of them in `clusters`.

### What the pipeline protects you from

Several steps cannot simply be run again on a populated database:

| Steps | When run again |
|-------|----------------|
| `initdb` | Re-creates all tables: **all data is lost** |
| `functional`, `ontologies`, `tr_families` | Delete their table and load it again, which also removes the links from every species to it |
| `interproscan`, `go`, `cazymes` | Add the same annotations again (duplicates) |
| `clusters` | Skips networks that already have clusters |
| `species`, `expression`, `networks` | Skip what is already in the database (they do not update it) |
| `descriptions`, `specificity`, `trs`, `families`, `counts` | Safe: they update, replace or add only what is missing |

For this reason, the pipeline:

- refuses `initdb`, `functional`, `ontologies` and `tr_families` on a database that already has species (use `--force` only if you know what you are doing);
- refuses `--add-species` if a species in `SPECIES_ARRAY` is already in the database, except when resuming with `--from`.

### Running the scripts directly

The pipeline only calls the scripts in `CoNekT/scripts/add/` (data loading) and `CoNekT/scripts/build/` (computed data), with arguments taken from the configuration file. They can also be run directly, for development or debugging. Each run recorded in `pipeline_<step>.log` starts with the exact command the pipeline used (with the password hidden), and every script describes its options with `--help`:

```bash
source CoNekT/bin/activate
CoNekT/scripts/add/add_expression_data.py --help
```

Keep in mind the table above: most scripts do not replace existing data, and some duplicate it. Step-by-step examples: [Data population guide](CoNekT/docs/source/populate_conekt.md).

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
xdg-open build/index.html          # on a desktop
```

`xdg-open` only exists on a desktop. On a server or VM without a graphical interface, serve the `build` folder and open it through an SSH tunnel (`http://localhost:8000`), as in [section 6](#accessing-the-site-from-another-computer):

```bash
python3 -m http.server 8000 --bind 127.0.0.1 --directory build   # from CoNekT/docs; Ctrl+C to stop
ssh -N -L 8000:127.0.0.1:8000 user@server                          # on your computer
```

When there is one more hop (a VM inside the server), use `--bind 0.0.0.0` and point the tunnel to the VM address. Alternatively, copy the folder to your computer: `scp -r user@server:<repository>/CoNekT/docs/build .`

Other guides:

- [Database setup](CoNekT/docs/source/conekt_grasses_mariadb.md)
- [Data population guide](CoNekT/docs/source/populate_conekt.md)
- [Alembic Migration Guide](CoNekT/docs/source/migrations.md)
- [Running tests](CoNekT/docs/source/run_tests.md)
- [Admin panel tutorials (from the original CoNekT)](CoNekT/docs/source/building/)

---

## Troubleshooting

| Problem | Likely cause | Solution |
|---------|-------------|----------|
| Packages compile against the wrong Python, or `pip` installs outside the project | A Conda environment is active (`(base)` in the prompt) | `conda deactivate`, then `source CoNekT/bin/activate` |
| `flask initdb`: *Could not locate a Flask application* | Command run outside `CoNekT/` | `cd CoNekT` before `flask initdb` |
| Tests fail with `Access denied for user 'conekt_grasses_admin'` | The password in `CoNekT/config.py` is wrong, or `conekt_grasses_db_test` does not exist | See [section 5](#5-running-the-tests) |
| The database user was created with the literal password `YOUR_DB_PASSWORD`, or you need to change it | The SQL block was run without replacing the placeholder | `sudo mariadb -e "ALTER USER 'conekt_grasses_admin'@'localhost' IDENTIFIED BY 'new_password';"`, then update `CoNekT/config.py` and `DB_PASSWORD` in `setup_variables.sh` |
| `Host '127.0.0.1' is not allowed to connect to this MariaDB server` (error 1130) | `skip_name_resolve` in the MariaDB configuration: the TCP connection from `127.0.0.1` no longer matches the `@localhost` account | Remove `skip_name_resolve` and restart MariaDB |
| `populate_conekt_grasses.sh: Permission denied` | Execute bit lost when copying the file | `chmod +x CoNekT/scripts/populate_conekt_grasses.sh` |
| `Configuration file not found ... setup_variables.sh` | Configuration not created | `cp setup_variables.template.sh setup_variables.sh` |
| `max_allowed_packet` error | Packet size too small | Set `max_allowed_packet = 512M` ([3.2](#32-increase-max_allowed_packet)) |
| `Error parsing annotation line` | Annotation line without 9/10 columns (often an empty last line) | `awk -F'\t' '{print NF}' FILE \| sort \| uniq -c` must show only 9 or 10 |
| Expression step fails on an ontology term | PO/PECO term in the annotation file not present in `po.obo`/`peco.obo` | Fix the term, or update the ontology files and re-run `--only ontologies` |
| `Problems in NETWORKS` before the first step | A network file in `NETWORKS` does not exist (often an example entry left from the template) | List only the networks of the species being loaded |
| `Already in database ...` with `--add-species` | A species in `SPECIES_ARRAY` was already loaded | Remove it from `SPECIES_ARRAY`; to resume an interrupted run, use `--add-species --from <step>` |
| `Species 'X' is in SPECIES_ARRAY but not in info_species.tsv` | Code mismatch, or the line is commented with `#` | Use the same code in the folder, the table and `SPECIES_ARRAY` |
| Specificity results differ between installations | `scipy` missing (older `requirements.txt`): the fuzzy method silently falls back to a fixed threshold | `pip install -r requirements.txt` (includes `scipy`) |
| Flask app does not start | `CoNekT/config.py` missing or wrong DB URI | See [section 4](#4-flask-configuration-and-database-initialization) |

---

## Contributing

1. Create a branch from the development branch: `git checkout -b feature/my-feature`
2. Commit your changes with clear messages
3. Run `./run_tests.sh` before pushing
4. Open a Pull Request describing what changed and how it was tested

Never commit credentials or local paths (`config.py`, `setup_*.sh`).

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

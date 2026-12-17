#!/usr/bin/env python3

import getpass
import argparse
import os
from collections import defaultdict

from sqlalchemy import create_engine
from sqlalchemy.ext.automap import automap_base
from sqlalchemy.orm import sessionmaker
from sqlalchemy.sql import select

from log_functions import *

parser = argparse.ArgumentParser(description='Add gene families to the database')
parser.add_argument('--orthogroups', type=str, metavar='Orthogroups.txt',
                    dest='orthogroups_file',
                    help='The Orthogroups.txt file from OrthoFinder',
                    required=True)
parser.add_argument('--description', type=str, metavar='Description',
                    dest='description',
                    help='Description of the method as it should appear in CoNekT',
                    required=True)
parser.add_argument('--db_admin', type=str, metavar='DB admin',
                    dest='db_admin',
                    help='The database admin user',
                    required=True)
parser.add_argument('--db_name', type=str, metavar='DB name',
                    dest='db_name',
                    help='The database name',
                    required=True)
parser.add_argument('--db_password', type=str, metavar='DB password',
                    dest='db_password',
                    help='The database password',
                    required=False)
parser.add_argument('--include-empty', action='store_true',
                    dest='include_empty',
                    help='Also create families without any gene loaded in the database '
                         '(by default only families with at least one loaded gene are created)')
parser.add_argument('--logdir', type=str, metavar='Log diretory',
                    dest='log_dir',
                    help='The directory containing temporary populate logs',
                    required=False)
parser.add_argument('--db_verbose', type=str, metavar='Database verbose',
                    dest='db_verbose',
                    help='Enable database verbose logging (true/false)',
                    required=False,
                    default="false")
parser.add_argument('--py_verbose', type=str, metavar='Python script verbose',
                    dest='py_verbose',
                    help='Enable python verbose logging (true/false)',
                    required=False,
                    default="true")

args = parser.parse_args()

db_password = args.db_password if args.db_password else getpass.getpass("Enter the database password: ")


BATCH_FAMILIES = 2000


def get_or_create_method(description):
    """
    Returns the id of the GeneFamilyMethod with this description, creating it if needed.
    Re-using an existing method allows the same Orthogroups.txt to be loaded again after
    new species were added to the database.
    """
    gfm = GeneFamilyMethod.__table__
    row = session.execute(select([gfm.c.id]).where(gfm.c.method == description)).fetchone()
    if row:
        logger.info(f"Gene family method '{description}' already exists (id {row.id}): "
                    f"adding only the families and genes that are not loaded yet.")
        return row.id

    result = session.execute(gfm.insert().values(method=description))
    session.commit()
    method_id = result.inserted_primary_key[0]
    logger.info(f"Created gene family method '{description}' (id {method_id}).")
    return method_id


def add_families_from_orthofinder(filename, description, include_empty=False):
    """
    Adds gene families from an OrthoFinder Orthogroups.txt file.

    The step can be run again with the same file (e.g. after adding a species):
      - families that already exist for this method are re-used (matched by name);
      - only genes that do not belong yet to a family of this method are linked;
      - families without any gene loaded in the database are not created,
        unless include_empty is True.
    """
    gf = GeneFamily.__table__
    sf = SequenceFamilyAssociation.__table__
    seq = Sequence.__table__

    logger.info(f"📂 Processing OrthoFinder file: {filename}")
    method_id = get_or_create_method(description)

    existing = {row.name: row.id for row in
                session.execute(select([gf.c.name, gf.c.id]).where(gf.c.method_id == method_id))}
    logger.info(f"Families already in the database for this method: {len(existing)}")

    assigned = {row.sequence_id for row in session.execute(
        select([sf.c.sequence_id])
        .select_from(sf.join(gf, sf.c.gene_family_id == gf.c.id))
        .where(gf.c.method_id == method_id))}
    logger.info(f"Genes already linked to a family of this method: {len(assigned)}")

    gene_hash = {}
    for row in session.execute(select([seq.c.name, seq.c.id]).where(seq.c.type == 'protein_coding')):
        if row.id not in assigned:
            gene_hash[row.name.lower()] = row.id
    logger.info(f"Protein coding genes to assign: {len(gene_hash)}")
    del assigned

    stats = defaultdict(int)
    new_families = []       # rows to insert in gene_families
    new_members = {}        # family name -> sequence ids (new families)
    associations = []       # (family id, sequence id) for families that already exist

    def flush():
        if new_families:
            session.execute(gf.insert(), new_families)
            names = [f['name'] for f in new_families]
            for row in session.execute(select([gf.c.name, gf.c.id]).where(gf.c.name.in_(names))):
                existing[row.name] = row.id
                associations.extend((row.id, s) for s in new_members[row.name])
            stats['families_created'] += len(new_families)
        if associations:
            session.execute(sf.insert(), [{'gene_family_id': f, 'sequence_id': s} for f, s in associations])
            stats['associations'] += len(associations)
        session.commit()
        new_families.clear()
        new_members.clear()
        associations.clear()

    try:
        with open(filename, "r") as f_in:
            for line_count, line in enumerate(f_in, start=1):
                line = line.strip()
                if not line:
                    continue

                orthofinder_id, *parts = line.split()
                orthofinder_id = orthofinder_id.rstrip(':')
                name = orthofinder_id.replace('OG', 'OG_%02d_' % method_id)

                members = []
                for p in parts:
                    sequence_id = gene_hash.pop(p.lower(), None)
                    if sequence_id is not None:
                        members.append(sequence_id)

                if name in existing:
                    if members:
                        stats['families_extended'] += 1
                        associations.extend((existing[name], s) for s in members)
                elif name in new_members:
                    new_members[name].extend(members)
                elif members or include_empty:
                    new_families.append({'name': name, 'original_name': orthofinder_id, 'method_id': method_id})
                    new_members[name] = members
                else:
                    stats['families_skipped_empty'] += 1

                if len(new_families) >= BATCH_FAMILIES or len(associations) >= 10 * BATCH_FAMILIES:
                    flush()

                if line_count % 50000 == 0:
                    logger.info(f"📊 Processed {line_count} lines from OrthoFinder file...")

        flush()
    except Exception:
        session.rollback()
        raise

    logger.info(f"✅ Finished processing {filename}")
    logger.info(f"   Families created: {stats['families_created']}")
    logger.info(f"   Existing families that received new genes: {stats['families_extended']}")
    logger.info(f"   Gene-family associations added: {stats['associations']}")
    if not include_empty:
        logger.info(f"   Families skipped (no gene loaded in the database): {stats['families_skipped_empty']}")
    logger.info(f"   Protein coding genes not found in any orthogroup: {len(gene_hash)}")


try:
    thisFileName = os.path.basename(__file__)
    log_dir = args.log_dir
    log_file_name = "gene_families"
    db_verbose = str2bool(args.db_verbose)
    py_verbose = str2bool(args.py_verbose)
    logger = setup_logger(log_dir=log_dir, base_filename=log_file_name, DBverbose=db_verbose, PYverbose=py_verbose)

    create_engine_string = f"mysql+pymysql://{args.db_admin}:{db_password}@localhost/{args.db_name}"
    engine = create_engine(create_engine_string, echo=db_verbose)

    Base = automap_base()
    Base.prepare(engine, reflect=True)

    GeneFamilyMethod = Base.classes.gene_family_methods
    GeneFamily = Base.classes.gene_families
    Sequence = Base.classes.sequences
    SequenceFamilyAssociation = Base.classes.sequence_family

    Session = sessionmaker(bind=engine)
    session = Session()

    add_families_from_orthofinder(args.orthogroups_file, args.description, args.include_empty)

    session.close()

except Exception as e:
    print_log_error(logger, e)
    logger.info(f" ---- ❌ An error occurred while executing {thisFileName}. Please fix the issue and rerun the script. ❌ ---- ")
    exit(1)

logger.info(f" ---- ✅ SUCCESS: All operations from {thisFileName} finished without errors! ✅ ---- ")

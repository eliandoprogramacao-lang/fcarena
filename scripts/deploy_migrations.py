#!/usr/bin/env python3
"""
Deploy SQL migrations to Supabase.
Supports two methods:
1. Direct PostgreSQL connection (DATABASE_URL)
2. Supabase SQL REST API (SUPABASE_SERVICE_KEY)

Usage:
  # Method 1: Using database URL (recommended)
  DATABASE_URL="postgresql://postgres.[project-ref]:[password]@aws-0-sa-east-1.pooler.supabase.com:6543/postgres" python3 deploy_migrations.py

  # Method 2: Using service role key
  SUPABASE_SERVICE_KEY="eyJ..." python3 deploy_migrations.py
"""
import os
import sys
import time

MIGRATIONS_DIR = "/home/z/my-project/supabase/migrations"
SUPABASE_URL = os.environ.get("SUPABASE_URL", "https://rbtxkyddcvnlgxmjpedd.supabase.co")
SUPABASE_SERVICE_KEY = os.environ.get("SUPABASE_SERVICE_KEY", "")
DATABASE_URL = os.environ.get("DATABASE_URL", "")

MIGRATION_FILES = [
    "0001_initial_schema.sql",
    "0002_draft_functions.sql",
    "0003_match_generation.sql",
    "0004_room_management.sql",
]


def deploy_via_psycopg2():
    """Deploy using direct PostgreSQL connection (most reliable for DDL)."""
    import psycopg2
    
    if not DATABASE_URL:
        print("DATABASE_URL not set")
        return False
    
    print(f"Connecting to database...")
    try:
        conn = psycopg2.connect(DATABASE_URL)
        conn.autocommit = True
        cur = conn.cursor()
        print("Connected successfully!\n")
    except Exception as e:
        print(f"Connection failed: {e}")
        return False
    
    all_ok = True
    for filename in MIGRATION_FILES:
        filepath = os.path.join(MIGRATIONS_DIR, filename)
        if not os.path.exists(filepath):
            print(f"SKIP: {filename} not found at {filepath}")
            continue
        
        with open(filepath, "r") as f:
            sql = f.read()
        
        print(f"Deploying: {filename}...", end=" ", flush=True)
        start = time.time()
        
        try:
            cur.execute(sql)
            elapsed = time.time() - start
            print(f"✓ ({elapsed:.1f}s)")
        except psycopg2.errors.DuplicateObject as e:
            print(f"⚠ Already exists: {e}")
        except psycopg2.errors.DuplicateTable as e:
            print(f"⚠ Already exists: {e}")
        except Exception as e:
            print(f"✗ Error: {e}")
            all_ok = False
    
    cur.close()
    conn.close()
    return all_ok


def deploy_via_sql_api():
    """Deploy SQL via Supabase SQL REST API."""
    import requests
    import json
    
    if not SUPABASE_SERVICE_KEY:
        print("SUPABASE_SERVICE_KEY not set")
        return False
    
    headers = {
        "apikey": SUPABASE_SERVICE_KEY,
        "Authorization": f"Bearer {SUPABASE_SERVICE_KEY}",
        "Content-Type": "application/json",
    }
    
    for filename in MIGRATION_FILES:
        filepath = os.path.join(MIGRATIONS_DIR, filename)
        if not os.path.exists(filepath):
            print(f"SKIP: {filename} not found")
            continue
        
        with open(filepath, "r") as f:
            sql = f.read()
        
        print(f"Deploying: {filename}...", end=" ", flush=True)
        
        # Split into individual statements to avoid timeout on large blocks
        # But actually, we need to send as one block for transactional DDL
        try:
            response = requests.post(
                f"{SUPABASE_URL}/rest/v1/rpc/",
                headers=headers,
                json={"query": sql},
                timeout=120
            )
            
            if response.status_code in [200, 201, 204]:
                print("✓")
            elif response.status_code == 404:
                # RPC endpoint doesn't support raw SQL
                # Try the database query endpoint
                print("trying direct SQL endpoint...")
                response = requests.post(
                    f"{SUPABASE_URL}/pg/query",
                    headers=headers,
                    json={"query": sql},
                    timeout=120
                )
                if response.status_code in [200, 201, 204]:
                    print("✓ (via /pg/query)")
                else:
                    print(f"✗ {response.status_code}: {response.text[:200]}")
            else:
                print(f"✗ {response.status_code}: {response.text[:200]}")
        except Exception as e:
            print(f"✗ Error: {e}")
    
    return True


def main():
    print("=" * 60)
    print("  EA FC Championship - Supabase Migration Deployer")
    print("=" * 60)
    print(f"Target: {SUPABASE_URL}")
    print()
    
    # Method 1: Try direct PostgreSQL connection
    if DATABASE_URL:
        print("Method: Direct PostgreSQL connection")
        success = deploy_via_psycopg2()
        if success:
            print("\n✓ All migrations deployed successfully!")
            return
        else:
            print("\n✗ Some migrations failed")
            return
    
    # Method 2: Try Supabase SQL REST API
    if SUPABASE_SERVICE_KEY:
        print("Method: Supabase SQL REST API")
        deploy_via_sql_api()
        return
    
    # No credentials provided
    print("⚠ No deployment credentials provided!\n")
    print("Choose one of these deployment methods:\n")
    print("━━━ Method 1: SQL Editor (Easiest) ━━━")
    print("1. Go to: https://supabase.com/dashboard/project/rbtxkyddcvnlgxmjpedd/sql")
    print("2. Create a new query")
    print("3. Copy & paste the contents of:")
    print(f"   {os.path.join(MIGRATIONS_DIR, 'combined_all_migrations.sql')}")
    print("4. Click 'Run'")
    print()
    print("━━━ Method 2: Database URL ━━━")
    print("1. Get your connection string from:")
    print("   Supabase Dashboard → Settings → Database → Connection string (URI)")
    print("2. Run:")
    print('   DATABASE_URL="postgresql://postgres.rbtxkyddcvnlgxmjpedd:YOUR-PASSWORD@aws-0-sa-east-1.pooler.supabase.com:6543/postgres" \\')
    print(f"   python3 {os.path.abspath(__file__)}")
    print()
    print("━━━ Method 3: Service Role Key ━━━")
    print("1. Get your service_role key from:")
    print("   Supabase Dashboard → Settings → API → service_role key")
    print("2. Run:")
    print('   SUPABASE_SERVICE_KEY="eyJ..." \\')
    print(f"   python3 {os.path.abspath(__file__)}")
    print()
    print("━━━ Method 4: Supabase CLI ━━━")
    print("1. Install: npm install -g supabase")
    print("2. Login: supabase login")
    print(f"3. Link: supabase link --project-ref rbtxkyddcvnlgxmjpedd")
    print("4. Push: supabase db push")


if __name__ == "__main__":
    main()

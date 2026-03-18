#!/usr/bin/env python3
"""Fetch task logs from a remote worker via SSM."""
import boto3, time, os

REGION = os.environ.get("PLIK_REGION", "us-east-2")
WORKER = os.environ.get("PLIK_WORKER_INSTANCE_ID")
JOB_ID = os.environ.get("PLIK_JOB_ID")
TASK_LOG_PATTERN = os.environ.get("PLIK_TASK_LOG", "task_2_2_*.log")

if not WORKER or not JOB_ID:
    print("Error: Set PLIK_WORKER_INSTANCE_ID and PLIK_JOB_ID environment variables")
    exit(1)

ssm = boto3.client('ssm', region_name=REGION)
REPO = f'/var/plik/jobs/{JOB_ID}/repo'

script = f"""#!/bin/bash
set +e
LOG=$(ls -t {REPO}/.ralph-logs/{TASK_LOG_PATTERN} 2>/dev/null | head -1)
if [ -n "$LOG" ]; then
    echo "=== Log file: $LOG ==="
    echo "=== Size: $(wc -c < $LOG) bytes ==="
    cat "$LOG"
else
    echo "No matching log found"
fi
"""

resp = ssm.send_command(
    InstanceIds=[WORKER],
    DocumentName='AWS-RunShellScript',
    Parameters={
        'commands': [script],
        'executionTimeout': ['60'],
    },
    TimeoutSeconds=60,
)
cmd_id = resp['Command']['CommandId']
for _ in range(20):
    time.sleep(3)
    try:
        inv = ssm.get_command_invocation(CommandId=cmd_id, InstanceId=WORKER)
        if inv['Status'] in ('Success', 'Failed', 'Cancelled', 'TimedOut'):
            out = inv.get('StandardOutputContent', '')
            print(out)
            err = inv.get('StandardErrorContent', '')
            if err:
                print('STDERR:', err)
            break
    except Exception:
        pass

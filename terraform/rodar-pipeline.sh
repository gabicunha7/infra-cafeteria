#!/bin/bash
# Roda o pipeline (bronze -> silver -> gold) agora, sem esperar o agendamento do Glue.
# Ordem: extrair_feriados + extrair_openmeteo, depois tratar_feriados + tratar_openmeteo, por fim tratar_gold.
# Antes: terraform apply (precisa das credenciais da AWS no terminal).
set -e
cd "$(dirname "$0")"

REGIAO=$(terraform output -raw aws_region)
JOBS=$(terraform output -json pipeline_jobs | python3 -c 'import json,sys; print(" ".join(json.load(sys.stdin)))')
read -r EXTRAIR_FERIADOS EXTRAIR_CLIMA TRATAR_FERIADOS TRATAR_CLIMA TRATAR_GOLD <<< "$JOBS"

iniciar() {
  aws glue start-job-run --region "$REGIAO" --job-name "$1" --query JobRunId --output text
}

esperar() {
  local job=$1 run=$2 estado
  while true; do
    estado=$(aws glue get-job-run --region "$REGIAO" --job-name "$job" --run-id "$run" \
      --query JobRun.JobRunState --output text)
    case "$estado" in
      SUCCEEDED) echo "  $job: ok"; return 0 ;;
      FAILED|ERROR|TIMEOUT|STOPPED)
        echo "  $job: $estado"
        aws glue get-job-run --region "$REGIAO" --job-name "$job" --run-id "$run" \
          --query JobRun.ErrorMessage --output text
        echo "  Logs: CloudWatch > /aws-glue/python-jobs/error (run $run)"
        exit 1 ;;
    esac
    sleep 15
  done
}

etapa() {
  echo "== $* =="
  local runs=()
  for job in "$@"; do runs+=("$job:$(iniciar "$job")"); done
  for item in "${runs[@]}"; do esperar "${item%%:*}" "${item#*:}"; done
}

etapa "$EXTRAIR_FERIADOS" "$EXTRAIR_CLIMA"
etapa "$TRATAR_FERIADOS" "$TRATAR_CLIMA"
etapa "$TRATAR_GOLD"

echo "Pipeline concluido. Grafana: $(terraform output -raw grafana_url)"

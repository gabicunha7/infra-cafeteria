# Agendamento das lambdas de extracao (EventBridge)
#
# As expressoes cron do EventBridge sao SEMPRE em UTC. Sao Paulo = UTC-3
# (sem horario de verao desde 2019), entao 06:00 em SP = 09:00 UTC.
# Formato: cron(minuto hora dia-do-mes mes dia-da-semana ano)

variable "cron_extracao_clima" {
  description = "Agenda da lambda de clima (Open-Meteo), em UTC. Padrao: todo dia as 06:00 de Sao Paulo."
  type        = string
  default     = "cron(0 9 * * ? *)"
}

variable "cron_extracao_feriados" {
  description = "Agenda da lambda de feriados (BrasilAPI), em UTC. Padrao: 1o de janeiro as 00:05 de Sao Paulo (virada do ano)."
  type        = string
  default     = "cron(5 3 1 1 ? *)"
}

locals {
  agendamentos_extracao = {
    extrair_openmeteo = {
      expressao = var.cron_extracao_clima
      descricao = "Extracao diaria do clima (Open-Meteo) para raw/bronze/clima"
    }
    extrair_feriados = {
      expressao = var.cron_extracao_feriados
      descricao = "Extracao anual dos feriados (BrasilAPI) na virada do ano para raw/bronze/feriados"
    }
  }
}

resource "aws_cloudwatch_event_rule" "extracao" {
  for_each = local.agendamentos_extracao

  name                = "${var.project_name}-agenda-${replace(each.key, "_", "-")}"
  description         = each.value.descricao
  schedule_expression = each.value.expressao

  tags = {
    Name = "${var.project_name}-agenda-${replace(each.key, "_", "-")}"
  }
}

resource "aws_cloudwatch_event_target" "extracao" {
  for_each = local.agendamentos_extracao

  rule = aws_cloudwatch_event_rule.extracao[each.key].name
  arn  = aws_lambda_function.extracao[each.key].arn

  # Se a API externa estiver fora, o EventBridge tenta de novo por ate 2h.
  retry_policy {
    maximum_retry_attempts       = 3
    maximum_event_age_in_seconds = 7200
  }
}

resource "aws_lambda_permission" "eventbridge_extracao" {
  for_each = local.agendamentos_extracao

  statement_id  = "AllowEventBridgeSchedule"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.extracao[each.key].function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.extracao[each.key].arn
}

output "agendamentos_extracao" {
  description = "Regras do EventBridge que disparam as lambdas de extracao (cron em UTC)"
  value       = { for k, r in aws_cloudwatch_event_rule.extracao : k => r.schedule_expression }
}

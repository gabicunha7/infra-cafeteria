# Wrapper do "terraform apply" para esta infra.
#
# Por que existe: a conta do AWS Academy Learner Lab tem uma SCP que nega
# explicitamente s3:GetBucketObjectLockConfiguration. O provider AWS chama essa
# API sempre que faz refresh de um bucket S3 ja existente no state (plan, apply,
# destroy) - e nao ha como evitar isso mudando versao de provider ou de codigo,
# e uma politica da conta, nao um bug. Rodar com -refresh=false evita a chamada
# e usa o ultimo estado conhecido, o que e seguro aqui porque essa infra e
# sempre recriada do zero (nao dependemos de detectar drift externo).
#
# Isso NAO cobre a criacao de um bucket novo: logo depois de criar, o provider
# tenta ler a configuracao de object lock pra popular o state, e essa leitura
# bate na mesma SCP. Isso marca o bucket como "tainted", o que forca
# destruir-e-recriar no proximo apply mesmo com -refresh=false - e recriar
# cai no mesmo erro de novo (loop). Este script detecta esse erro especifico
# e conserta sozinho: roda "terraform untaint" nos buckets S3 afetados e tenta
# o apply de novo automaticamente, uma vez.
#
# Uso: .\apply.ps1  (aceita os mesmos argumentos extras do terraform apply)

$ErrorActionPreference = "Continue"

terraform apply -refresh=false @args 2>&1 | Tee-Object -Variable applyLines
$exitCode = $LASTEXITCODE
$applyText = $applyLines | Out-String

if ($exitCode -ne 0 -and $applyText -match "GetBucketObjectLockConfiguration") {
    Write-Host ""
    Write-Host "==> Erro conhecido da SCP do AWS Academy (GetBucketObjectLockConfiguration)." -ForegroundColor Yellow
    Write-Host "==> Isso deixou bucket(s) S3 'tainted'. Rodando 'terraform untaint' e tentando de novo..." -ForegroundColor Yellow

    $s3Resources = terraform state list 2>$null | Where-Object { $_ -match '^aws_s3_bucket\.data\[' }

    if (-not $s3Resources) {
        Write-Host "==> Nenhum recurso aws_s3_bucket.data[...] encontrado no state - nao ha o que destaintar." -ForegroundColor Yellow
    } else {
        foreach ($res in $s3Resources) {
            Write-Host "    terraform untaint $res"
            terraform untaint $res
        }

        Write-Host ""
        Write-Host "==> Tentando 'terraform apply' de novo..." -ForegroundColor Yellow
        terraform apply -refresh=false @args
        $exitCode = $LASTEXITCODE
    }
}

exit $exitCode

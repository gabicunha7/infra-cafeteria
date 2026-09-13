# Wrapper do "terraform destroy" para esta infra - mesmo motivo do apply.ps1
# (SCP do AWS Academy bloqueia s3:GetBucketObjectLockConfiguration no refresh).
#
# Uso: .\destroy.ps1  (aceita os mesmos argumentos extras do terraform destroy)

terraform destroy -refresh=false @args

"""Robô que tenta criar o servidor Always Free da Oracle (Consultório Dra. Maria Regina).

Roda no GitHub Actions a cada 10 minutos. Faz até 3 tentativas por execução.
Se o servidor já existir, não faz nada. Não cria nada pago: só VM.Standard.A1.Flex
(2 OCPU / 12 GB / disco de 50 GB), dentro do limite Always Free.

As credenciais vêm dos segredos do repositório (nunca ficam no código).
A chave SSH pública vem do bucket privado "robo-config" na própria conta Oracle.
"""
import os
import sys
import time

import oci

NOME = "servidor-consultorio"
OCPU = 2
MEMORIA_GB = 12
DISCO_GB = 50
TENTATIVAS = 3
PAUSA_S = 110


def saida(chave, valor):
    arq = os.environ.get("GITHUB_OUTPUT")
    if arq:
        with open(arq, "a") as f:
            f.write(f"{chave}={valor}\n")


def so_pem(texto):
    # A Oracle às vezes acrescenta a linha "OCI_API_KEY" depois do fim da chave; ela é ignorada aqui.
    linhas = texto.replace("\r", "").strip().splitlines()
    ini = next(i for i, l in enumerate(linhas) if l.startswith("-----BEGIN"))
    fim = next(i for i, l in enumerate(linhas) if l.startswith("-----END"))
    return "\n".join(linhas[ini:fim + 1]) + "\n"


cfg = {
    "user": os.environ["OCI_USER"].strip(),
    "fingerprint": os.environ["OCI_FINGERPRINT"].strip(),
    "tenancy": os.environ["OCI_TENANCY"].strip(),
    "region": os.environ.get("OCI_REGION", "sa-saopaulo-1").strip(),
    "key_content": so_pem(os.environ["OCI_KEY"]),
}
oci.config.validate_config(cfg)
T = cfg["tenancy"]
sem_repeticao = oci.retry.NoneRetryStrategy()

compute = oci.core.ComputeClient(cfg)
rede = oci.core.VirtualNetworkClient(cfg)
identidade = oci.identity.IdentityClient(cfg)
armazenamento = oci.object_storage.ObjectStorageClient(cfg)

existentes = [
    i for i in compute.list_instances(T, display_name=NOME).data
    if i.lifecycle_state not in ("TERMINATED", "TERMINATING")
]
if existentes:
    print(f"O servidor {NOME} já existe ({existentes[0].lifecycle_state}). Nada a fazer.")
    saida("criado", "ja_existe")
    sys.exit(0)

ad = identidade.list_availability_domains(T).data[0].name
vcn = rede.list_vcns(T, display_name="rede-consultorio").data[0]
subrede = rede.list_subnets(T, vcn_id=vcn.id, display_name="subrede-publica").data[0]
imagem = compute.list_images(
    T,
    operating_system="Canonical Ubuntu",
    operating_system_version="24.04",
    shape="VM.Standard.A1.Flex",
    sort_by="TIMECREATED",
    sort_order="DESC",
).data[0]
ns = armazenamento.get_namespace().data
chave = armazenamento.get_object(ns, "robo-config", "chave_ssh_publica.pub").data.content.decode().strip()
print(f"Zona {ad} | imagem {imagem.display_name} | chave SSH carregada")

detalhes = oci.core.models.LaunchInstanceDetails(
    compartment_id=T,
    availability_domain=ad,
    display_name=NOME,
    shape="VM.Standard.A1.Flex",
    shape_config=oci.core.models.LaunchInstanceShapeConfigDetails(ocpus=OCPU, memory_in_gbs=MEMORIA_GB),
    source_details=oci.core.models.InstanceSourceViaImageDetails(image_id=imagem.id, boot_volume_size_in_gbs=DISCO_GB),
    create_vnic_details=oci.core.models.CreateVnicDetails(subnet_id=subrede.id, assign_public_ip=True),
    metadata={"ssh_authorized_keys": chave},
)

for n in range(1, TENTATIVAS + 1):
    try:
        r = compute.launch_instance(detalhes, retry_strategy=sem_repeticao)
        print(f"SUCESSO na tentativa {n}: servidor criado ({r.data.lifecycle_state}).")
        saida("criado", "true")
        sys.exit(0)
    except oci.exceptions.ServiceError as e:
        print(f"Tentativa {n}: {e.status} {e.code} - {str(e.message)[:90]}")
        if n < TENTATIVAS:
            time.sleep(PAUSA_S)

saida("criado", "false")
print("Sem vaga nesta rodada. O GitHub roda de novo em cerca de 10 minutos.")

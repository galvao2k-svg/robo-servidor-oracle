"""Cria as 2 máquinas pequenas Always Free da Oracle (VM.Standard.E2.1.Micro, 1 OCPU / 1 GB).

12/12/2026: a máquina grande (A1) segue sem vaga; estas duas entram no lugar até ela sair.
  - micro-n8n       -> n8n (automação)
  - micro-whatsapp  -> Evolution API (WhatsApp)
Só cria o shape VM.Standard.E2.1.Micro, que é Always Free (no máximo 2 por conta).
Se a máquina já existir, não faz nada. Quando faltar vaga, o fluxo tenta de novo a cada ~10 minutos. Disco de 50 GB cada (o limite gratuito é 200 GB no total).
As credenciais vêm dos segredos do repositório; a chave SSH pública, do bucket privado "robo-config".
"""
import os
import sys
import time

import oci

NOMES = ["micro-n8n", "micro-whatsapp"]
SHAPE = "VM.Standard.E2.1.Micro"
DISCO_GB = 50


def saida(chave, valor):
    arq = os.environ.get("GITHUB_OUTPUT")
    if arq:
        with open(arq, "a") as f:
            f.write(f"{chave}={valor}\n")


def resumo(texto):
    print(texto)
    arq = os.environ.get("GITHUB_STEP_SUMMARY")
    if arq:
        with open(arq, "a") as f:
            f.write(texto + "\n\n")


def so_pem(texto):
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
compute = oci.core.ComputeClient(cfg)
rede = oci.core.VirtualNetworkClient(cfg)
identidade = oci.identity.IdentityClient(cfg)
armazenamento = oci.object_storage.ObjectStorageClient(cfg)

ad = identidade.list_availability_domains(T).data[0].name
vcn = rede.list_vcns(T, display_name="rede-consultorio").data[0]
subrede = rede.list_subnets(T, vcn_id=vcn.id, display_name="subrede-publica").data[0]
imagens = compute.list_images(
    T, operating_system="Canonical Ubuntu", operating_system_version="24.04",
    shape=SHAPE, sort_by="TIMECREATED", sort_order="DESC").data
imagem = next((i for i in imagens if "Minimal" not in i.display_name), imagens[0])
ns = armazenamento.get_namespace().data
chave = armazenamento.get_object(ns, "robo-config", "chave_ssh_publica.pub").data.content.decode().strip()
print(f"Zona {ad} | imagem {imagem.display_name} | chave SSH carregada")


def ip_publico(inst_id):
    for va in compute.list_vnic_attachments(T, instance_id=inst_id).data:
        v = rede.get_vnic(va.vnic_id).data
        if v.public_ip:
            return v.public_ip
    return "ainda sem IP"


criadas, falhas = 0, 0
for nome in NOMES:
    ja = [i for i in compute.list_instances(T, display_name=nome).data
          if i.lifecycle_state not in ("TERMINATED", "TERMINATING")]
    if ja:
        resumo(f"- **{nome}** já existe ({ja[0].lifecycle_state}), IP {ip_publico(ja[0].id)}")
        criadas += 1
        continue
    det = oci.core.models.LaunchInstanceDetails(
        compartment_id=T, availability_domain=ad, display_name=nome, shape=SHAPE,
        source_details=oci.core.models.InstanceSourceViaImageDetails(image_id=imagem.id, boot_volume_size_in_gbs=DISCO_GB),
        create_vnic_details=oci.core.models.CreateVnicDetails(subnet_id=subrede.id, assign_public_ip=True),
        metadata={"ssh_authorized_keys": chave},
    )
    try:
        inst = compute.launch_instance(det).data
        inst = oci.wait_until(compute, compute.get_instance(inst.id), "lifecycle_state", "RUNNING", max_wait_seconds=900).data
        resumo(f"- **{nome}** criada e ligada (RUNNING), IP {ip_publico(inst.id)}")
        criadas += 1
    except oci.exceptions.ServiceError as e:
        print(f"- {nome} não foi criada: {e.status} {e.code} - {str(e.message)[:120]}")
        falhas += 1
    time.sleep(60)  # pausa entre as duas para não estourar o limite de chamadas (erro 429)

saida("criadas", str(criadas))
saida("prontas", "true" if criadas == len(NOMES) else "false")
print("As duas máquinas estão prontas." if criadas == len(NOMES) else "Ainda falta máquina; nova tentativa na próxima rodada.")

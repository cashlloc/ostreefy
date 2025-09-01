SHELL=/bin/bash
YCONFIG=config.yaml
PRIV=$(shell yq -r '.priv' ${YCONFIG})
OS=$(shell yq -r '.os' ${YCONFIG})
TAG=$(shell yq -r '.tag' ${YCONFIG})
IMAGE_NAME=$(shell yq -r '.image_name' ${YCONFIG})
MOUNTPOINT_SYSROOT=$(shell yq -r '.mountpoint_sysroot' ${YCONFIG})
QEMU_SYSIMG_SIZE=$(shell yq -r '.qemu_sysimg_size' ${YCONFIG})
QEMU_VARIMG_SIZE=$(shell yq -r '.qemu_varimg_size' ${YCONFIG})
QEMU_KERNEL=$(shell yq -r '.qemu_kernel' ${YCONFIG})
QEMU_INITRAMFS=$(shell yq -r '.qemu_initramfs' ${YCONFIG})
QEMU_DEBUG_DIR=$(shell yq -r '.qemu_debug_dir' ${YCONFIG})
QEMU_CORES=$(shell yq -r '.qemu_cores' ${YCONFIG})
QEMU_RAM=$(shell yq -r '.qemu_ram' ${YCONFIG})

ifeq (, $(shell which ostree))
	$(error "No ostree in $(PATH), consider installing it")
endif

create-config:
	@cat $(PWD)/configs/* >> $(PWD)/config.yaml

clean-config:
	@rm $(PWD)/config.yaml

create-sysroot-qemu-qcow2-img:
	@$(PRIV) qemu-img create -f qcow2 sysroot.img $(QEMU_SYSIMG_SIZE)G
	@$(PRIV) qemu-nbd --connect=/dev/nbd0 sysroot.img
	@echo "label:gpt" | $(PRIV) sfdisk /dev/nbd0
	@echo ",,L" | $(PRIV) sfdisk /dev/nbd0 --append
	@$(PRIV) mkfs.ext4 /dev/nbd0p1
	@$(PRIV) qemu-nbd --disconnect /dev/nbd0

create-sysroot-qemu-raw-img:
	@$(PRIV) qemu-img create -f raw sysroot.img $(QEMU_SYSIMG_SIZE)G
	@$(PRIV) losetup -f -P sysroot.img
	@echo "label:gpt" | $(PRIV) sfdisk /dev/loop1
	@echo ",,L" | $(PRIV) sfdisk /dev/loop1 --append
	@$(PRIV) mkfs.ext4 /dev/loop1p1
	@$(PRIV) losetup -d /dev/loop1

mount-sysroot-qcow2-img:
	@$(PRIV) qemu-nbd --connect=/dev/nbd0 sysroot.img
	@$(PRIV) mount /dev/nbd0p1 $(MOUNTPOINT_SYSROOT)

mount-sysroot-raw-img:
	@$(PRIV) losetup -f -P sysroot.img
	@$(PRIV) mount /dev/loop1p1 $(MOUNTPOINT_SYSROOT)

prepare-sysroot:
	@$(PRIV) ostree admin init-fs $(MOUNTPOINT_SYSROOT)

create-var-qemu-img:
	@$(PRIV) qemu-img create -f qcow2 var.img $(QEMU_VARIMG_SIZE)G
	@$(PRIV) qemu-nbd --connect=/dev/nbd1 var.img
	@echo "label:gpt" | $(PRIV) sfdisk /dev/nbd1
	@echo ",,L" | $(PRIV) sfdisk /dev/nbd1 --append
	@$(PRIV) mkfs.ext4 -L OSTREEVAR /dev/nbd1p1
	@$(PRIV) qemu-nbd --disconnect /dev/nbd1

target-base:
	@jinja2 Containerfiles/target-base.j2 $(YCONFIG) -o Containerfiles/target-base
	@$(PRIV) podman build -t ostreefy-$(OS)-target-base:$(TAG) -f Containerfiles/target-base
	@rm Containerfiles/target-base

commit-base: 
	@jinja2 Containerfiles/commit-base.j2 $(YCONFIG) -o Containerfiles/commit-base
	@$(PRIV) podman build -v $(MOUNTPOINT_SYSROOT):/sysroot:rw,Z -t $(IMAGE_NAME)-commit-base:$(TAG) -f Containerfiles/commit-base
	@rm Containerfiles/commit-base

run-base: 
	@$(PRIV) podman run -it -t $(IMAGE_NAME)-target-base:$(TAG)

commit-base-nocache: 
	@jinja2 Containerfiles/commit-base.j2 $(YCONFIG) -o Containerfiles/commit-base
	@$(PRIV) podman build --no-cache -v $(MOUNTPOINT_SYSROOT):/sysroot:rw,Z -t $(IMAGE_NAME)-commit-base:$(TAG) -f Containerfiles/commit-base
	@rm Containerfiles/commit-base

initramfs:
	@$(PRIV) podman build -v $(PWD)/$(QEMU_DEBUG_DIR):/mnt -t $(IMAGE_NAME)-initramfs:$(TAG) -f Containerfiles/initramfs

kernel:
	@jinja2 Containerfiles/kernel.j2 $(YCONFIG) -o Containerfiles/kernel
	@$(PRIV) podman build -v $(PWD)/$(QEMU_DEBUG_DIR):/mnt:rw,Z -t $(IMAGE_NAME)-$(OS)-kernel:$(TAG) -f Containerfiles/kernel
	@rm Containerfiles/kernel

run:
	@$(PRIV) qemu-system-x86_64 --enable-kvm -smp $(QEMU_CORES) -m $(QEMU_RAM) \
		-kernel $(QEMU_DEBUG_DIR)/$(QEMU_KERNEL)  -initrd $(QEMU_DEBUG_DIR)/$(QEMU_INITRAMFS) \
		-append "os=$(OS) checksum=25a7e1e7bb5e4430642499e1fb75c302b4cbc66603f572206d06e7b83dba53a3 root=UUID=71177dd4-9db1-4baf-88a7-5cacf122d8ff id=0" \
		-hda sysroot.img -hdb var.img

run-nographic:
	@$(PRIV) qemu-system-x86_64 -nographic --enable-kvm -smp $(QEMU_CORES) -m $(QEMU_RAM) \
		-kernel $(QEMU_DEBUG_DIR)/$(QEMU_KERNEL)  -initrd $(QEMU_DEBUG_DIR)/$(QEMU_INITRAMFS) \
		-append "os=$(OS) checksum=39b871cb58d1e80b9a49913ee095a8548752a8aa8f2f0cb569a251dbf047859c root=UUID=e259c4cf-f0ca-4a78-a700-92c78108037a id=0 console=ttyS0" \
		-hda sysroot.img -hdb var.img

qemu-qcow2-clean: create-config clean-sysroot-qemu-img create-sysroot-qemu-qcow2-img create-var-qemu-img mount-sysroot-qcow2-img prepare-sysroot target-base commit-base clean-config

qemu-qcow2-clean-nocache: create-config clean-sysroot-qemu-img create-sysroot-qemu-qcow2-img create-var-qemu-img mount-sysroot-qcow2-img prepare-sysroot target-base commit-base-nocache clean-config

qemu-qcow2-noclean: create-config create-sysroot-qemu-qcow2-img mount-sysroot-qcow2-img create-var-qemu-img prepare-sysroot target-base commit-base-nocache clean-config

qemu-qcow2-noclean-nocache: create-config create-sysroot-qemu-qcow2-img mount-sysroot-qcow2-img create-var-qemu-img prepare-sysroot target-base commit-base-nocache clean-config 


qemu-raw-clean: create-config clean-sysroot-qemu-img create-sysroot-qemu-raw-img create-var-qemu-img mount-sysroot-raw-img prepare-sysroot target-base commit-base clean-config

qemu-raw-clean-nocache: create-config clean-sysroot-qemu-img create-sysroot-qemu-raw-img create-var-qemu-img mount-sysroot-raw-img prepare-sysroot target-base commit-base-nocache clean-config

qemu-raw-noclean: create-config create-sysroot-qemu-raw-img mount-sysroot-raw-img create-var-qemu-img prepare-sysroot target-base commit-base-nocache clean-config

qemu-raw-noclean-nocache: create-config create-sysroot-qemu-raw-img mount-sysroot-raw-img create-var-qemu-img prepare-sysroot target-base commit-base-nocache clean-config 



umount-sysroot-qemu-img:
	@$(PRIV) umount -R $(MOUNTPOINT_SYSROOT)
	@$(PRIV) qemu-nbd --disconnect /dev/nbd0

clean-sysroot-qemu-img:
	@$(PRIV) rm sysroot.img

clean-var-qemu-img:
	@$(PRIV) rm var.img

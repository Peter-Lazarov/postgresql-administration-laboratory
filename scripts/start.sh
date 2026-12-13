#!/bin/bash

VM_NAME="rocky9-a"

# default network start
virsh --connect qemu:///system net-start default 2>/dev/null

virsh --connect qemu:///system start "$VM_NAME"

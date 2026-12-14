gdb set $vcpu0 = (struct kvm_vcpu *)@VCPU0_ADDR@
gdb set $vmx0 = (struct vcpu_vmx *)((char *)$vcpu0 - (unsigned long)&((struct vcpu_vmx *)0)->vcpu)
p $vmx0->loaded_vmcs
p &$vmx0->vmcs01
p $vmx0->loaded_vmcs->controls_shadow.pin
p $vmx0->loaded_vmcs->controls_shadow.secondary_exec
p vmcs_config.pin_based_exec_ctrl
p vmcs_config.cpu_based_exec_ctrl
p vmcs_config.cpu_based_2nd_exec_ctrl
p $vcpu0->arch.cpuid_nent
p $vcpu0->arch.cpuid_entries
p $vcpu0->arch.cpuid_entries[0].function
p $vcpu0->arch.cpuid_entries[0].eax
p $vmx0->loaded_vmcs->msr_bitmap

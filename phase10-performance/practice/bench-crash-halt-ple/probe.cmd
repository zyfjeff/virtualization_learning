gdb set $kvm = (struct kvm *)@KVM_ADDR@
gdb set $vcpu0 = (struct kvm_vcpu *)@VCPU0_ADDR@
gdb set $vmx0 = (struct vcpu_vmx *)((char *)$vcpu0 - (unsigned long)&((struct vcpu_vmx *)0)->vcpu)
p halt_poll_ns
p halt_poll_ns_grow
p halt_poll_ns_shrink
p $vcpu0->halt_poll_ns
p $kvm->max_halt_poll_ns
p $vmx0->ple_window
p ple_window
p $kvm->nr_memslots_dirty_logging.counter
p $vcpu0->stat.generic.halt_successful_poll
p $vcpu0->stat.generic.halt_attempted_poll

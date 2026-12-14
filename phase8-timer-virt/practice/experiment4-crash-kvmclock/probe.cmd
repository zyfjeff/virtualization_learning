gdb set $kvm = (struct kvm *)@KVM_ADDR@
gdb set $vcpu0 = (struct kvm_vcpu *)@VCPU0_ADDR@
p $kvm->arch.kvmclock_offset
p $kvm->arch.use_master_clock
p $kvm->arch.master_kernel_ns
p $vcpu0->arch.tsc_offset
p $vcpu0->arch.tsc_scaling_ratio
p $vcpu0->arch.apic->lapic_timer.period
p $vcpu0->arch.apic->lapic_timer.timer_advance_ns
p $vcpu0->arch.apic->lapic_timer.timer_mode
p $vcpu0->arch.hv_clock.version
p $vcpu0->arch.hv_clock.tsc_timestamp

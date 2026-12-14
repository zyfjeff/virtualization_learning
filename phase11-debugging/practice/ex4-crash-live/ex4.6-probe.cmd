gdb set $vcpu0 = (struct kvm_vcpu *)@VCPU0_ADDR@
p $vcpu0->mode
p $vcpu0->requests
p $vcpu0->wait.task
p $vcpu0->preempted
p $vcpu0->cpu
p $vcpu0->stat.generic.halt_wakeup

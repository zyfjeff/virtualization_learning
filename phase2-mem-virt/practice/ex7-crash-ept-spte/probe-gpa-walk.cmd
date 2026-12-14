gdb set $kvm = (struct kvm *)@KVM_ADDR@
gdb set $pob = page_offset_base
gdb set $nid = $kvm->memslots[0]->node_idx
gdb set $ioff = (unsigned long)&((struct kvm_memory_slot *)0)->id_node[0] + $nid * sizeof(struct hlist_node)
gdb set $mb0 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[0].first - $ioff)
p $mb0->base_gfn
p $mb0->npages
p/x $mb0->userspace_addr
gdb set $mb1 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[1].first - $ioff)
p $mb1->base_gfn
p $mb1->npages
p/x $mb1->userspace_addr
gdb set $mb2 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[2].first - $ioff)
p $mb2->base_gfn
p $mb2->npages
p/x $mb2->userspace_addr
gdb set $mb3 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[3].first - $ioff)
p $mb3->base_gfn
p $mb3->npages
p/x $mb3->userspace_addr
gdb set $mb4 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[4].first - $ioff)
p $mb4->base_gfn
p $mb4->npages
p/x $mb4->userspace_addr
gdb set $mb5 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[5].first - $ioff)
p $mb5->base_gfn
p $mb5->npages
p/x $mb5->userspace_addr
gdb set $mb6 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[6].first - $ioff)
p $mb6->base_gfn
p $mb6->npages
p/x $mb6->userspace_addr
gdb set $mb7 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[7].first - $ioff)
p $mb7->base_gfn
p $mb7->npages
p/x $mb7->userspace_addr
gdb set $mb8 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[8].first - $ioff)
p $mb8->base_gfn
p $mb8->npages
p/x $mb8->userspace_addr
gdb set $mb9 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[9].first - $ioff)
p $mb9->base_gfn
p $mb9->npages
p/x $mb9->userspace_addr
gdb set $mb10 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[10].first - $ioff)
p $mb10->base_gfn
p $mb10->npages
p/x $mb10->userspace_addr
gdb set $mb11 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[11].first - $ioff)
p $mb11->base_gfn
p $mb11->npages
p/x $mb11->userspace_addr
gdb set $mb12 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[12].first - $ioff)
p $mb12->base_gfn
p $mb12->npages
p/x $mb12->userspace_addr
gdb set $mb13 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[13].first - $ioff)
p $mb13->base_gfn
p $mb13->npages
p/x $mb13->userspace_addr
gdb set $mb14 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[14].first - $ioff)
p $mb14->base_gfn
p $mb14->npages
p/x $mb14->userspace_addr
gdb set $mb15 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[15].first - $ioff)
p $mb15->base_gfn
p $mb15->npages
p/x $mb15->userspace_addr
gdb set $mb16 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[16].first - $ioff)
p $mb16->base_gfn
p $mb16->npages
p/x $mb16->userspace_addr
gdb set $mb17 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[17].first - $ioff)
p $mb17->base_gfn
p $mb17->npages
p/x $mb17->userspace_addr
gdb set $mb18 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[18].first - $ioff)
p $mb18->base_gfn
p $mb18->npages
p/x $mb18->userspace_addr
gdb set $mb19 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[19].first - $ioff)
p $mb19->base_gfn
p $mb19->npages
p/x $mb19->userspace_addr
gdb set $mb20 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[20].first - $ioff)
p $mb20->base_gfn
p $mb20->npages
p/x $mb20->userspace_addr
gdb set $mb21 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[21].first - $ioff)
p $mb21->base_gfn
p $mb21->npages
p/x $mb21->userspace_addr
gdb set $mb22 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[22].first - $ioff)
p $mb22->base_gfn
p $mb22->npages
p/x $mb22->userspace_addr
gdb set $mb23 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[23].first - $ioff)
p $mb23->base_gfn
p $mb23->npages
p/x $mb23->userspace_addr
gdb set $mb24 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[24].first - $ioff)
p $mb24->base_gfn
p $mb24->npages
p/x $mb24->userspace_addr
gdb set $mb25 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[25].first - $ioff)
p $mb25->base_gfn
p $mb25->npages
p/x $mb25->userspace_addr
gdb set $mb26 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[26].first - $ioff)
p $mb26->base_gfn
p $mb26->npages
p/x $mb26->userspace_addr
gdb set $mb27 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[27].first - $ioff)
p $mb27->base_gfn
p $mb27->npages
p/x $mb27->userspace_addr
gdb set $mb28 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[28].first - $ioff)
p $mb28->base_gfn
p $mb28->npages
p/x $mb28->userspace_addr
gdb set $mb29 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[29].first - $ioff)
p $mb29->base_gfn
p $mb29->npages
p/x $mb29->userspace_addr
gdb set $mb30 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[30].first - $ioff)
p $mb30->base_gfn
p $mb30->npages
p/x $mb30->userspace_addr
gdb set $mb31 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[31].first - $ioff)
p $mb31->base_gfn
p $mb31->npages
p/x $mb31->userspace_addr
gdb set $mb32 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[32].first - $ioff)
p $mb32->base_gfn
p $mb32->npages
p/x $mb32->userspace_addr
gdb set $mb33 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[33].first - $ioff)
p $mb33->base_gfn
p $mb33->npages
p/x $mb33->userspace_addr
gdb set $mb34 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[34].first - $ioff)
p $mb34->base_gfn
p $mb34->npages
p/x $mb34->userspace_addr
gdb set $mb35 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[35].first - $ioff)
p $mb35->base_gfn
p $mb35->npages
p/x $mb35->userspace_addr
gdb set $mb36 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[36].first - $ioff)
p $mb36->base_gfn
p $mb36->npages
p/x $mb36->userspace_addr
gdb set $mb37 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[37].first - $ioff)
p $mb37->base_gfn
p $mb37->npages
p/x $mb37->userspace_addr
gdb set $mb38 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[38].first - $ioff)
p $mb38->base_gfn
p $mb38->npages
p/x $mb38->userspace_addr
gdb set $mb39 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[39].first - $ioff)
p $mb39->base_gfn
p $mb39->npages
p/x $mb39->userspace_addr
gdb set $mb40 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[40].first - $ioff)
p $mb40->base_gfn
p $mb40->npages
p/x $mb40->userspace_addr
gdb set $mb41 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[41].first - $ioff)
p $mb41->base_gfn
p $mb41->npages
p/x $mb41->userspace_addr
gdb set $mb42 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[42].first - $ioff)
p $mb42->base_gfn
p $mb42->npages
p/x $mb42->userspace_addr
gdb set $mb43 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[43].first - $ioff)
p $mb43->base_gfn
p $mb43->npages
p/x $mb43->userspace_addr
gdb set $mb44 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[44].first - $ioff)
p $mb44->base_gfn
p $mb44->npages
p/x $mb44->userspace_addr
gdb set $mb45 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[45].first - $ioff)
p $mb45->base_gfn
p $mb45->npages
p/x $mb45->userspace_addr
gdb set $mb46 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[46].first - $ioff)
p $mb46->base_gfn
p $mb46->npages
p/x $mb46->userspace_addr
gdb set $mb47 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[47].first - $ioff)
p $mb47->base_gfn
p $mb47->npages
p/x $mb47->userspace_addr
gdb set $mb48 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[48].first - $ioff)
p $mb48->base_gfn
p $mb48->npages
p/x $mb48->userspace_addr
gdb set $mb49 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[49].first - $ioff)
p $mb49->base_gfn
p $mb49->npages
p/x $mb49->userspace_addr
gdb set $mb50 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[50].first - $ioff)
p $mb50->base_gfn
p $mb50->npages
p/x $mb50->userspace_addr
gdb set $mb51 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[51].first - $ioff)
p $mb51->base_gfn
p $mb51->npages
p/x $mb51->userspace_addr
gdb set $mb52 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[52].first - $ioff)
p $mb52->base_gfn
p $mb52->npages
p/x $mb52->userspace_addr
gdb set $mb53 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[53].first - $ioff)
p $mb53->base_gfn
p $mb53->npages
p/x $mb53->userspace_addr
gdb set $mb54 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[54].first - $ioff)
p $mb54->base_gfn
p $mb54->npages
p/x $mb54->userspace_addr
gdb set $mb55 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[55].first - $ioff)
p $mb55->base_gfn
p $mb55->npages
p/x $mb55->userspace_addr
gdb set $mb56 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[56].first - $ioff)
p $mb56->base_gfn
p $mb56->npages
p/x $mb56->userspace_addr
gdb set $mb57 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[57].first - $ioff)
p $mb57->base_gfn
p $mb57->npages
p/x $mb57->userspace_addr
gdb set $mb58 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[58].first - $ioff)
p $mb58->base_gfn
p $mb58->npages
p/x $mb58->userspace_addr
gdb set $mb59 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[59].first - $ioff)
p $mb59->base_gfn
p $mb59->npages
p/x $mb59->userspace_addr
gdb set $mb60 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[60].first - $ioff)
p $mb60->base_gfn
p $mb60->npages
p/x $mb60->userspace_addr
gdb set $mb61 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[61].first - $ioff)
p $mb61->base_gfn
p $mb61->npages
p/x $mb61->userspace_addr
gdb set $mb62 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[62].first - $ioff)
p $mb62->base_gfn
p $mb62->npages
p/x $mb62->userspace_addr
gdb set $mb63 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[63].first - $ioff)
p $mb63->base_gfn
p $mb63->npages
p/x $mb63->userspace_addr
gdb set $mb64 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[64].first - $ioff)
p $mb64->base_gfn
p $mb64->npages
p/x $mb64->userspace_addr
gdb set $mb65 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[65].first - $ioff)
p $mb65->base_gfn
p $mb65->npages
p/x $mb65->userspace_addr
gdb set $mb66 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[66].first - $ioff)
p $mb66->base_gfn
p $mb66->npages
p/x $mb66->userspace_addr
gdb set $mb67 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[67].first - $ioff)
p $mb67->base_gfn
p $mb67->npages
p/x $mb67->userspace_addr
gdb set $mb68 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[68].first - $ioff)
p $mb68->base_gfn
p $mb68->npages
p/x $mb68->userspace_addr
gdb set $mb69 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[69].first - $ioff)
p $mb69->base_gfn
p $mb69->npages
p/x $mb69->userspace_addr
gdb set $mb70 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[70].first - $ioff)
p $mb70->base_gfn
p $mb70->npages
p/x $mb70->userspace_addr
gdb set $mb71 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[71].first - $ioff)
p $mb71->base_gfn
p $mb71->npages
p/x $mb71->userspace_addr
gdb set $mb72 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[72].first - $ioff)
p $mb72->base_gfn
p $mb72->npages
p/x $mb72->userspace_addr
gdb set $mb73 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[73].first - $ioff)
p $mb73->base_gfn
p $mb73->npages
p/x $mb73->userspace_addr
gdb set $mb74 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[74].first - $ioff)
p $mb74->base_gfn
p $mb74->npages
p/x $mb74->userspace_addr
gdb set $mb75 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[75].first - $ioff)
p $mb75->base_gfn
p $mb75->npages
p/x $mb75->userspace_addr
gdb set $mb76 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[76].first - $ioff)
p $mb76->base_gfn
p $mb76->npages
p/x $mb76->userspace_addr
gdb set $mb77 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[77].first - $ioff)
p $mb77->base_gfn
p $mb77->npages
p/x $mb77->userspace_addr
gdb set $mb78 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[78].first - $ioff)
p $mb78->base_gfn
p $mb78->npages
p/x $mb78->userspace_addr
gdb set $mb79 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[79].first - $ioff)
p $mb79->base_gfn
p $mb79->npages
p/x $mb79->userspace_addr
gdb set $mb80 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[80].first - $ioff)
p $mb80->base_gfn
p $mb80->npages
p/x $mb80->userspace_addr
gdb set $mb81 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[81].first - $ioff)
p $mb81->base_gfn
p $mb81->npages
p/x $mb81->userspace_addr
gdb set $mb82 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[82].first - $ioff)
p $mb82->base_gfn
p $mb82->npages
p/x $mb82->userspace_addr
gdb set $mb83 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[83].first - $ioff)
p $mb83->base_gfn
p $mb83->npages
p/x $mb83->userspace_addr
gdb set $mb84 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[84].first - $ioff)
p $mb84->base_gfn
p $mb84->npages
p/x $mb84->userspace_addr
gdb set $mb85 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[85].first - $ioff)
p $mb85->base_gfn
p $mb85->npages
p/x $mb85->userspace_addr
gdb set $mb86 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[86].first - $ioff)
p $mb86->base_gfn
p $mb86->npages
p/x $mb86->userspace_addr
gdb set $mb87 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[87].first - $ioff)
p $mb87->base_gfn
p $mb87->npages
p/x $mb87->userspace_addr
gdb set $mb88 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[88].first - $ioff)
p $mb88->base_gfn
p $mb88->npages
p/x $mb88->userspace_addr
gdb set $mb89 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[89].first - $ioff)
p $mb89->base_gfn
p $mb89->npages
p/x $mb89->userspace_addr
gdb set $mb90 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[90].first - $ioff)
p $mb90->base_gfn
p $mb90->npages
p/x $mb90->userspace_addr
gdb set $mb91 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[91].first - $ioff)
p $mb91->base_gfn
p $mb91->npages
p/x $mb91->userspace_addr
gdb set $mb92 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[92].first - $ioff)
p $mb92->base_gfn
p $mb92->npages
p/x $mb92->userspace_addr
gdb set $mb93 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[93].first - $ioff)
p $mb93->base_gfn
p $mb93->npages
p/x $mb93->userspace_addr
gdb set $mb94 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[94].first - $ioff)
p $mb94->base_gfn
p $mb94->npages
p/x $mb94->userspace_addr
gdb set $mb95 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[95].first - $ioff)
p $mb95->base_gfn
p $mb95->npages
p/x $mb95->userspace_addr
gdb set $mb96 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[96].first - $ioff)
p $mb96->base_gfn
p $mb96->npages
p/x $mb96->userspace_addr
gdb set $mb97 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[97].first - $ioff)
p $mb97->base_gfn
p $mb97->npages
p/x $mb97->userspace_addr
gdb set $mb98 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[98].first - $ioff)
p $mb98->base_gfn
p $mb98->npages
p/x $mb98->userspace_addr
gdb set $mb99 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[99].first - $ioff)
p $mb99->base_gfn
p $mb99->npages
p/x $mb99->userspace_addr
gdb set $mb100 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[100].first - $ioff)
p $mb100->base_gfn
p $mb100->npages
p/x $mb100->userspace_addr
gdb set $mb101 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[101].first - $ioff)
p $mb101->base_gfn
p $mb101->npages
p/x $mb101->userspace_addr
gdb set $mb102 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[102].first - $ioff)
p $mb102->base_gfn
p $mb102->npages
p/x $mb102->userspace_addr
gdb set $mb103 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[103].first - $ioff)
p $mb103->base_gfn
p $mb103->npages
p/x $mb103->userspace_addr
gdb set $mb104 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[104].first - $ioff)
p $mb104->base_gfn
p $mb104->npages
p/x $mb104->userspace_addr
gdb set $mb105 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[105].first - $ioff)
p $mb105->base_gfn
p $mb105->npages
p/x $mb105->userspace_addr
gdb set $mb106 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[106].first - $ioff)
p $mb106->base_gfn
p $mb106->npages
p/x $mb106->userspace_addr
gdb set $mb107 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[107].first - $ioff)
p $mb107->base_gfn
p $mb107->npages
p/x $mb107->userspace_addr
gdb set $mb108 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[108].first - $ioff)
p $mb108->base_gfn
p $mb108->npages
p/x $mb108->userspace_addr
gdb set $mb109 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[109].first - $ioff)
p $mb109->base_gfn
p $mb109->npages
p/x $mb109->userspace_addr
gdb set $mb110 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[110].first - $ioff)
p $mb110->base_gfn
p $mb110->npages
p/x $mb110->userspace_addr
gdb set $mb111 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[111].first - $ioff)
p $mb111->base_gfn
p $mb111->npages
p/x $mb111->userspace_addr
gdb set $mb112 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[112].first - $ioff)
p $mb112->base_gfn
p $mb112->npages
p/x $mb112->userspace_addr
gdb set $mb113 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[113].first - $ioff)
p $mb113->base_gfn
p $mb113->npages
p/x $mb113->userspace_addr
gdb set $mb114 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[114].first - $ioff)
p $mb114->base_gfn
p $mb114->npages
p/x $mb114->userspace_addr
gdb set $mb115 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[115].first - $ioff)
p $mb115->base_gfn
p $mb115->npages
p/x $mb115->userspace_addr
gdb set $mb116 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[116].first - $ioff)
p $mb116->base_gfn
p $mb116->npages
p/x $mb116->userspace_addr
gdb set $mb117 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[117].first - $ioff)
p $mb117->base_gfn
p $mb117->npages
p/x $mb117->userspace_addr
gdb set $mb118 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[118].first - $ioff)
p $mb118->base_gfn
p $mb118->npages
p/x $mb118->userspace_addr
gdb set $mb119 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[119].first - $ioff)
p $mb119->base_gfn
p $mb119->npages
p/x $mb119->userspace_addr
gdb set $mb120 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[120].first - $ioff)
p $mb120->base_gfn
p $mb120->npages
p/x $mb120->userspace_addr
gdb set $mb121 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[121].first - $ioff)
p $mb121->base_gfn
p $mb121->npages
p/x $mb121->userspace_addr
gdb set $mb122 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[122].first - $ioff)
p $mb122->base_gfn
p $mb122->npages
p/x $mb122->userspace_addr
gdb set $mb123 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[123].first - $ioff)
p $mb123->base_gfn
p $mb123->npages
p/x $mb123->userspace_addr
gdb set $mb124 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[124].first - $ioff)
p $mb124->base_gfn
p $mb124->npages
p/x $mb124->userspace_addr
gdb set $mb125 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[125].first - $ioff)
p $mb125->base_gfn
p $mb125->npages
p/x $mb125->userspace_addr
gdb set $mb126 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[126].first - $ioff)
p $mb126->base_gfn
p $mb126->npages
p/x $mb126->userspace_addr
gdb set $mb127 = (struct kvm_memory_slot *)((char *)$kvm->memslots[0]->id_hash[127].first - $ioff)
p $mb127->base_gfn
p $mb127->npages
p/x $mb127->userspace_addr
gdb set $gpa = @GPA@
gdb set $root = (@ROOT_HPA@ & 0x0000fffffffff000)
gdb set $pml4e = *(unsigned long *)($root + (($gpa >> 39) & 0x1ff)*8 + $pob)
gdb set $pdpte = *(unsigned long *) (($pml4e & 0x0000fffffffff000) + (($gpa >> 30) & 0x1ff)*8 + $pob)
gdb set $pde = *(unsigned long *) (($pdpte & 0x0000fffffffff000) + (($gpa >> 21) & 0x1ff)*8 + $pob)
gdb set $pte = *(unsigned long *) (($pde & 0x0000fffffffff000) + (($gpa >> 12) & 0x1ff)*8 + $pob)
gdb set $hpa = ($pte & 0x0000fffffffff000) + ($gpa & 0xfff)
p/x $gpa
p/x $pml4e
p/x $pdpte
p/x $pde
p/x $pte
p/x $hpa
p/x *(unsigned long *)($hpa + $pob)
p/x *(unsigned long *)($hpa + $pob + 8)
